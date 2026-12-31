import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes,randomUUID as id} from 'node:crypto';
import {chmodSync,writeFileSync,readFileSync,copyFileSync} from 'node:fs';
import {dirname,join} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {fixture} from './workspace-fixture.ts';
import {Database} from '../lib/carry/database.ts';
import {accountAction,receiptKey} from '../lib/carry/account-store.ts';
import {attestCleanup} from '../lib/carry/removal.ts';
import {digest,workOSLogin} from '../lib/carry/identity.ts';
import {execute} from '../lib/carry/workspace.ts';
import {sharingDefaults} from '../lib/carry/sharing.ts';
import {reconcileWorker,queueJob,checkpoint} from '../lib/carry/personal-worker.ts';
import {allowDelivery,deliver} from '../lib/carry/decision-store.ts';
import {protect,recover,admit,readHead,inventory} from '../scripts/recover-store.ts';

function lab(t:TestContext){
  const f=fixture(t);
  const path=f.db.db.location('main')!,folder=dirname(path);
  const target=join(folder,'restore.sqlite');
  const keyFile=join(folder,'key'),log=join(folder,'recovery.sqlite');
  const settings={keyFile,log};
  writeFileSync(keyFile,randomBytes(32),{mode:0o600,flag:'wx'});
  chmodSync(path,0o600);
  function start(){
    f.db.close();
    const anchor=protect(path,settings);
    f.restart(settings);
    assert.deepEqual(inventory(f.db.db),anchor.inventory);
    return anchor;
  }
  return {path,f,folder,target,keyFile,log,settings,start};
}

test('restore a stopped service from a snapshot and all acknowledged changes, retaining files, review and checkpoint without restoring authority',async t=>{
  const s=lab(t),{f}=s;
  const a=f.device('iPhone'),pad=f.device('iPad'),other=f.device('iPhone','limited');
  const owner=a.owner,space=a.create(),first=a.write(space,'Reeds by the bridge.'),second=pad.write(space,'Follow this count.');
  const oldToken=workOSLogin(f.db,{subject:'invented-1',providerSession:id(),name:'Field'},'iPhone');
  const {scope,proof}=a.send({action:'previewShare',owner,scope:{
    ...sharingDefaults(),space,recipient:other.send({action:'sharing',owner:other.owner}).sharing!.address,
    role:'viewer',expires:Date.now()+3600_000}}).sharePlan!;
  const {invitation}=a.send({...a.mutation(),action:'collaborate',command:{kind:'invite',scope,proof}}).receipt!;
  other.send({...other.mutation(),action:'collaborate',command:{kind:'respond',choice:'accept',access:{invitation:invitation!,version:1}}});
  const access={invitation:invitation!,version:2};
  assert(other.send({action:'sharedContent',space,note:first.note,owner:other.owner,access}).room);
  const operation=id();
  const job={operation,note:second.note,revision:1};
  let binding='';
  await reconcileWorker(f.db,owner,{slots:1,perWorkerCents:1,totalCents:1,until:Date.now()+3600_000},async v=>{
    binding=v.binding;return 'ready';
  });
  queueJob(f.db,owner,job);
  checkpoint(f.db,owner,binding,operation,'one');
  const outside={kind:'outside' as const,method:'share' as const,destination:'Workshop',recipients:['First reader'],message:'Read this.'};
  const grant=allowDelivery(f.db,owner,space,outside,Date.now()+3600_000);
  const decision=a.send({...a.mutation(),action:'decision',space,command:{kind:'prepare',proposal:{
    source:{note:second.note,revision:1},summary:'Send the selected note',effect:{...outside,grant}}}}).receipt!.decision!;
  const old=pad.create(),retiring=pad.write(old,'Remove this project.');
  const initial=s.start();
  const amended={...first,operation:id(),base:1,text:'Counted 38 reeds by the bridge.'};
  const receipt=pad.send(amended).receipt!;
  a.send({...a.mutation(),action:'collaborate',command:{kind:'withdraw',access}});
  a.send({...a.mutation(),action:'decision',space,command:{kind:'respond',decision,choice:'approve',version:1}});
  const pending=a.send({...a.mutation(),action:'decision',space,command:{kind:'prepare',proposal:{
    source:{note:second.note,revision:1},summary:'Verify',effect:{kind:'warning',target:{note:first.note,revision:2},detail:'Check the observation.'}}}}).receipt!.decision!;
  const bytes=Buffer.from('Forty. Corrected to thirty-eight.');
  const file=id();
  await a.upload({...a.mutation(),action:'importSource',space,file,name:'reading.txt',data:bytes.toString('base64'),bytes:bytes.length});
  pad.remove(old);
  pad.erase(old);
  checkpoint(f.db,owner,binding,operation,'two');
  const expected=inventory(f.db.db);
  const stamp=readHead(s.settings);
  assert(stamp.position>1);
  assert(!readFileSync(s.log).includes(Buffer.from('Counted 38')));
  const time=performance.now();
  f.db.close();
  const report=recover(s.target,s.settings,stamp.seal);
  assert.deepEqual(report.before,initial.inventory);
  assert.deepEqual(report.after,expected);
  assert.throws(()=>new Database(s.target,s.settings),/isolated/);
  assert.throws(()=>admit(s.target,s.settings,initial.inventory.digest));
  const accepted=admit(s.target,s.settings,expected.digest);
  assert.equal(accepted.inventory.receiptDigest,expected.receiptDigest);
  assert.equal(accepted.inventory.checkpoints,1);
  assert.throws(()=>new Database(s.path,s.settings),/protection/);
  const db=new Database(s.target,s.settings);
  t.after(()=>db.close());
  const elapsed=performance.now()-time;
  assert.throws(()=>execute(db,'workos',oldToken,{action:'read'}),{code:'signed_out'});
  const token=workOSLogin(db,{subject:'invented-1',providerSession:id(),name:'Field'},'iPhone');
  const result=execute(db,'workos',token,{action:'read'}).reply.data!;
  assert.equal(result.notes.find(n=>n.id===first.note)?.blocks[0].text,amended.text);
  assert(!result.notes.some(n=>n.id===retiring.note));
  assert.equal(result.library!.decisions!.find(d=>d.id===pending)?.state,'open');
  assert.notEqual(result.library!.decisions!.find(d=>d.id===decision)?.state,'approved');
  assert.deepEqual(Buffer.from(db.one<{original:Uint8Array}>('SELECT original FROM source_versions WHERE file=?',file)!.original),bytes);
  assert.equal(db.one<{checkpoint:string}>('SELECT checkpoint FROM worker_jobs WHERE operation=?',operation)?.checkpoint,'two');
  assert.equal(db.one<{state:string}>('SELECT state FROM project_shares WHERE id=?',invitation!)!.state,'withdrawn');
  assert.equal(db.all('SELECT 1 FROM delivery_grants').length,0);
  assert.equal(db.all("SELECT 1 FROM workers WHERE status!='retired'").length,0);
  assert.deepEqual(execute(db,'workos',token,amended).reply.receipt,receipt);
  const limited=workOSLogin(db,{subject:'limited',providerSession:id(),name:'Limited'},'iPhone');
  assert.throws(()=>execute(db,'workos',limited,{action:'sharedContent',space,note:first.note,owner:other.owner,access}));
  await deliver(db,owner,decision,{perform:async()=>assert.fail('Unexpected resend'),lookup:async()=>assert.fail('Unexpected dispatch')});
  t.diagnostic(JSON.stringify({milliseconds:Math.round(elapsed),positions:stamp.position,receipts:expected.receipts,
    revisions:expected.versions,originals:expected.originals,checkpoints:expected.checkpoints}));
});

test('a failed transaction, missing journal, stale receipt or changed recovery file cannot release a candidate',t=>{
  const s=lab(t),{f}=s;
  const phone=f.device('iPhone'),space=phone.create();
  const initial=s.start();
  assert.throws(()=>f.db.atomic(()=>{
    f.db.run("UPDATE spaces SET title='Changed'");
    throw Error('interrupted');
  }),/interrupted/);
  assert.equal(readHead(s.settings).seal,initial.seal);
  phone.write(space,'Archived example.');
  const head=readHead(s.settings);
  assert.throws(()=>recover(s.target,s.settings,initial.seal));
  assert.throws(()=>new Database(s.path),/protection/);
  const bad=join(s.folder,'damaged');
  copyFileSync(s.log,bad);
  const malformed=new DatabaseSync(bad);
  malformed.prepare('DELETE FROM frames WHERE position=1').run();malformed.close();
  assert.throws(()=>recover(s.target,{...s.settings,log:bad},head.seal));
  const restored=recover(s.target,s.settings,head.seal);
  phone.write(space,'Newer acceptance');
  assert.throws(()=>admit(s.target,s.settings,restored.after.digest));
  assert.throws(()=>new Database(s.target,s.settings),/isolated/);
});

test('a protected snapshot restores private proposal inputs with the accepted revision',t=>{
  const s=lab(t),{f}=s;
  const pad=f.device('iPad'),phone=f.device('iPhone'),space=pad.create();
  const draft=pad.write(space,'Original.');
  // Emulate a database created before private originals were introduced.
  f.db.db.exec('DROP TABLE merge_proposals');
  s.start();
  assert.equal(phone.read().library?.mergeHistory,true);
  pad.send({...draft,...pad.mutation(),base:1,text:'West bank.'});
  const review=phone.send({...draft,...phone.mutation(),base:1,text:'East bank.'}).receipt?.review;
  assert(review);
  pad.send({...pad.mutation(),action:'resolve',review,base:2,choice:'combine',keepOriginals:true,
    title:'Field work',text:'Compared both banks.'});
  const expected=inventory(f.db.db);
  f.db.close();
  const copy=recover(s.target,s.settings,readHead(s.settings).seal);
  assert.deepEqual(copy.after,expected);
  const candidate=new DatabaseSync(s.target,{readOnly:true});
  try{
    assert.equal(candidate.prepare('SELECT body FROM merge_proposals WHERE note=? AND revision=3').get(draft.note)?.body,'East bank.');
  }finally{candidate.close()}
});

test('a new key and compact snapshot retain the latest accepted versions and allow a second recovery',t=>{
  const s=lab(t),{f}=s;
  const phone=f.device('iPhone'),space=phone.create();
  s.start();
  phone.write(space,'One.');
  const rotated={log:join(s.folder,'second.sqlite'),keyFile:join(s.folder,'next-key')};
  writeFileSync(rotated.keyFile,randomBytes(32),{mode:0o600});
  f.db.close();
  const previous=readHead(s.settings);
  protect(s.path,rotated,s.settings);
  assert.throws(()=>readHead(s.settings));
  assert.throws(()=>recover(s.target,s.settings,previous.seal));
  f.restart(rotated);
  phone.write(space,'Two.');
  const expected=inventory(f.db.db);
  f.db.close();
  const copy=recover(s.target,rotated,readHead(rotated).seal);
  assert.deepEqual(copy.after,expected);
  assert.equal(copy.after.versions,2);
});

test('a pre-deletion snapshot cannot return erased account data or lose the offline removal check',t=>{
  const s=lab(t),{f}=s;
  const phone=f.device('iPhone'),space=phone.create(),owner=phone.owner;
  phone.write(space,'Private work before erasure.');
  const other=f.device('iPad','separate');
  other.write(other.create(),'Keep the separate project.');
  const sign=(db:Database)=>workOSLogin(db,{subject:'invented-1',name:'Reader',providerSession:id(),authenticatedAt:Date.now()},'iPhone');
  const original=sign(f.db),reference=id();
  const check=digest('carry-device-removal:'+owner+':'+digest(original));
  f.db.run("INSERT INTO alert_schedules VALUES(?,?,?)",owner,id(),'{}');
  f.db.run('INSERT INTO visitor_inboxes VALUES(?,?,?,1)',id(),owner,Date.now()+300_000);
  const initial=s.start();
  accountAction(f.db,'workos',original,{kind:'prepare',owner,reference});
  const fresh=sign(f.db);
  const review=accountAction(f.db,'workos',fresh,{kind:'review',owner,reference}).reply.accountInfo!;
  assert(review.fresh);
  const removed=accountAction(f.db,'workos',fresh,{kind:'remove',owner,reference,revision:review.revision,
    confirmation:'DELETE',removeOwnedProjects:true}).reply.removal!;
  assert(removed.backupReview);
  assert.throws(()=>attestCleanup(f.db,receiptKey(reference),'backups','b'.repeat(64)),/Rotate/);
  const expected=inventory(f.db.db);
  const head=readHead(s.settings);
  f.db.close();
  assert.throws(()=>recover(s.target,s.settings,initial.seal));
  const result=recover(s.target,s.settings,head.seal);
  assert.deepEqual(result.before,initial.inventory);
  assert.deepEqual(result.after,expected);
  admit(s.target,s.settings,expected.digest);
  const db=new Database(s.target,s.settings);
  try{
    for(const table of ['spaces','notes','versions','operations','worker_jobs','devices','alert_schedules','visitor_inboxes'])
      assert(!db.one('SELECT 1 FROM '+table+' WHERE owner=?',owner),table);
    assert(!db.one('SELECT 1 FROM owners WHERE id=?',owner));
    assert(db.one('SELECT 1 FROM notes WHERE owner=?',other.owner));
    assert.throws(()=>execute(db,'workos',original,{action:'read'}),{code:'signed_out'});
    assert.deepEqual(accountAction(db,'workos','',{kind:'status',reference}).reply.removal,removed);
    assert.equal(accountAction(db,'workos','',{kind:'deviceRemoval',check}).reply.deviceRemoved,true);
    const newAccount=execute(db,'workos',sign(db),{action:'read'}).reply.data!;
    assert.notEqual(newAccount.owner,owner);
    assert.deepEqual(newAccount.notes,[]);
    assert.deepEqual(newAccount.spaces,[]);
    assert.deepEqual(db.all('PRAGMA foreign_key_check'),[]);
  }finally{db.close()}
});
