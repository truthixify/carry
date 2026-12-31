import test from 'node:test';
import { strict as assert } from 'node:assert';
import { randomUUID as id,randomBytes } from 'node:crypto';
import { fixture } from './workspace-fixture.ts';
import { apply,download,inventedFiles,prepare,review,start,uploadPart } from './interchange.ts';
import { pack,sha,unpack } from '../lib/carry/archive.ts';
import { chunkBytes } from '../lib/carry/transfer.ts';
import { linkedFile } from '../lib/carry/sources.ts';

test('resume a folder across devices and restarts, confirm once and remap repeated titles, links and originals',async t=>{
  const f=fixture(t),a=f.device(),b=f.device('iPad'),other=f.device('iPhone','another');
  const p=a.create(),files=inventedFiles();
  files.set('North/Field/Diagram.sketch',randomBytes(chunkBytes+135));
  const draft=await start(a,files);
  const part=await uploadPart(a,draft,files,3);
  assert.equal(part.received,chunkBytes);
  assert.deepEqual(await uploadPart(a,draft,files,3),part);
  const different=new Map(files);
  different.set('North/Field/Diagram.sketch',Buffer.alloc(chunkBytes+135));
  await assert.rejects(uploadPart(a,draft,different,3),/changed/);
  await assert.rejects(a.portable({kind:'preview',transfer:draft.id}),/Resume/);
  f.restart();
  const resumed=(await b.portable({kind:'list'})).transfers![0];
  assert.deepEqual(resumed,part);
  assert.deepEqual((await other.portable({kind:'list'})).transfers,[]);
  await assert.rejects(other.portable({kind:'preview',transfer:draft.id}),/unavailable/);
  const job=await review(b,files,resumed);
  assert.equal(job.title,'River (2)');
  const r=job.report!;
  assert.deepEqual([r.notes,r.files,r.folders,r.tables,r.links,r.annotations],[3,4,3,1,1,1]);
  assert.deepEqual(r.entries.map(e=>e.path).sort(),[...files.keys()].sort());
  assert.deepEqual(r.omissions,[{reason:'Unresolved destinations',count:1}]);
  assert.match(r.warnings.join(' '),/binary original/);
  assert.equal(f.db.one<{n:number}>('SELECT count(*) n FROM transfer_chunks')!.n,0);
  assert.deepEqual(a.read().spaces.map(s=>s.id),[p]);
  assert.throws(()=>apply(other,job),/unavailable/);
  assert.throws(()=>apply(a,{...job,proof:'0'.repeat(64)}),/changed/);
  assert.deepEqual((await a.portable({kind:'preview',transfer:job.id})).transfer,job);
  f.restart();
  const receipt=apply(b,job);
  assert.deepEqual(apply(a,job),receipt);
  assert.deepEqual((await b.portable({kind:'list'})).transfers,[]);
  const state=a.read(),space=receipt.space!;
  assert.equal(state.spaces.length,2);
  assert.equal(state.notes.length,3);
  assert.equal(state.notes.filter(n=>n.title==='Survey').length,2);
  const from=state.notes.find(n=>n.blocks.some(b=>b.kind==='link'))!;
  const to=state.notes.find(n=>n.id===from.blocks.find(b=>b.kind==='link')?.target)!;
  assert(to&&to.id!==from.id);
  assert.equal(to.title,'Survey');
  assert.equal(from.blocks.find(b=>b.style==='heading')?.text,'Lagoon');
  assert(from.blocks.some(b=>Array.isArray(b.marks)&&b.marks.length===1));
  assert.deepEqual(state.notes.flatMap(n=>n.blocks).find(b=>b.kind==='table')?.rows,
    [['Station','Reading'],['Estuary, north','34'],['South','36']]);
  const sources=state.library!.files!;
  assert.equal(sources.length,files.size);
  for(const m of sources) {
    const bytes=a.send({action:'readSource',owner:a.owner,space,file:m.file,include:'original'}).sourceFile!.data!;
    assert.deepEqual(Buffer.from(bytes,'base64'),files.get(m.importPath!));
  }
  assert.throws(()=>a.send({action:'importProject',owner:a.owner,operation:job.id,transfer:job.id,proof:'1'.repeat(64)}),/different saved result/);
  await assert.rejects(start(a,files,'River','rename',job.id),/list/);
});

test('an interrupted final write rolls back project, originals and notes and keeps the preview for retry',async t=>{
  const f=fixture(t),a=f.device(),files=inventedFiles();
  a.create();
  const staged=await review(a,files,await start(a,files,'River','keep'));
  f.db.db.exec("CREATE TEMP TRIGGER no_space BEFORE INSERT ON versions BEGIN SELECT RAISE(ABORT,'injected full storage'); END");
  assert.throws(()=>apply(a,staged),/injected full storage/);
  assert.equal(a.read().spaces.length,1);
  assert.equal(a.read().library?.files,undefined);
  assert.equal(a.read().notes.length,0);
  f.restart();
  assert.deepEqual((await a.portable({kind:'list'})).transfers,[staged]);
  const receipt=apply(a,staged);
  assert.equal(a.read().spaces.find(s=>s.id===receipt.space)?.title,'River');
  assert.equal(a.read().notes.length,3);
  assert.equal(a.read().library?.files?.length,4);
});

test('verify each upload, reject ambiguous paths, cancel or expire temporary copies and refuse a stale snapshot',async t=>{
  const f=fixture(t),a=f.device(),b=f.device('iPhone'),files=inventedFiles(),space=a.create();
  const n=a.write(space,'Keep the real project.');
  await assert.rejects(start(a,new Map([['../unsafe.txt',Buffer.from('no')]])),/relative folder path/);
  await assert.rejects(start(a,new Map([['Name.txt',Buffer.alloc(0)],['name.txt',Buffer.alloc(0)]])),/once/);
  const file=new Map([['sample.txt',Buffer.from('first')]]);
  const job=await start(a,file);
  file.set('sample.txt',Buffer.from('other'));
  await assert.rejects(review(a,file,job),/did not match/);
  await b.portable({kind:'discard',transfer:job.id});
  await b.portable({kind:'discard',transfer:job.id});
  const later=await start(b,files);
  await uploadPart(a,later,files,1);
  f.db.run('UPDATE project_transfers SET expires=0');
  a.read();
  assert.equal(f.db.one<{n:number}>('SELECT count(*) n FROM transfer_chunks')!.n,0);
  assert.deepEqual((await a.portable({kind:'list'})).transfers,[]);
  const fresh=await prepare(a,space);
  const data=await download(b,fresh);
  assert.equal(sha(await download(a,fresh)),sha(data));
  const laterDevice=f.device('iPad');
  laterDevice.write(laterDevice.create(),'Work in a different project.');
  assert.deepEqual((await laterDevice.portable({kind:'list'})).transfers,[fresh]);
  assert.deepEqual(await download(laterDevice,fresh),data);
  await assert.rejects(b.portable({kind:'download',transfer:fresh.id,proof:'0'.repeat(64),offset:0}),/changed/);
  b.write(space,'Additional note');
  await assert.rejects(download(a,fresh),/project changed/);
  assert.deepEqual((await a.portable({kind:'list'})).transfers,[]);
  assert.equal(a.read().notes.find(x=>x.id===n.note)?.blocks[0].text,n.text);
});

test('editable ZIP reopens, restores into a different account, verifies sidecars and rewires internal references',async t=>{
  const f=fixture(t),a=f.device(),b=f.device('iPhone','other'),files=inventedFiles();
  const first=apply(a,await review(a,files));
  const prior=a.read(),p=first.space!;
  const item=await prepare(a,p,{annotations:true,history:true});
  const zip=await download(a,item),archive=await unpack(zip);
  const manifest=JSON.parse(archive.get('manifest.json')!.toString());
  assert.equal(manifest.format,'carry-editable');
  assert.equal(manifest.originals.length,4);
  assert.equal(manifest.notes.length,3);
  assert.equal(JSON.stringify(manifest).includes(a.owner),false);
  assert.equal(JSON.stringify(manifest).includes(p),false);
  assert.equal(JSON.stringify(manifest).includes(prior.device),false);
  const q=await review(b,new Map([['Project.zip',zip]]));
  const copy=apply(b,q),state=b.read();
  assert(copy.space&&copy.space!==p);
  assert.equal(state.spaces.length,1);
  assert.equal(state.notes.length,3);
  assert.deepEqual(state.reviews,[]);
  assert(!state.library?.decisions?.length&&!state.library?.box?.length&&!state.library?.pendingInvitations);
  assert.equal(q.report!.annotations,1);
  const ids=new Set(state.notes.map(n=>n.id));
  for(const n of prior.notes) assert(!ids.has(n.id));
  for(const n of state.notes) {
    for(const block of n.blocks) {
      assert(!prior.notes.some(old=>old.blocks.some(o=>o.id===block.id)));
      if(block.kind==='link') assert(ids.has(String(block.target)));
      if(linkedFile(block)) assert(state.library!.files!.some(x=>x.file===block.file&&x.digest===block.digest));
    }
  }
  for(const m of state.library!.files!) {
    assert(!prior.library!.files!.some(x=>x.file===m.file));
    assert.equal(m.digest,sha(files.get(m.importPath!)!));
  }
  const csv=[...archive.keys()].find(path=>path.endsWith('.csv')&&path.startsWith('Tables/'))!;
  archive.get(csv)![0]=49;
  await assert.rejects(review(b,new Map([['Broken.zip',pack(archive)]])),/missing or changed/);
  assert.equal(b.read().spaces.length,1);
  await assert.rejects(a.portable({kind:'download',transfer:id(),proof:item.proof!,offset:0}),/unavailable/);
});

test('SQLite page limit interrupts a real file save without losing the preview or hiding SQLITE_FULL',async t=>{
  const f=fixture(t),a=f.device();
  const bytes=randomBytes(1024*1024);
  const preview=await review(a,new Map([['Map.unknown',bytes]]));
  f.db.db.exec('VACUUM');
  const count=f.db.one<{page_count:number}>('PRAGMA page_count')!.page_count;
  f.db.db.exec('PRAGMA max_page_count='+count);
  assert.throws(()=>apply(a,preview),{errcode:13});
  assert.equal(a.read().spaces.length,0);
  assert.equal(a.read().library?.files,undefined);
  assert.equal(f.db.db.isTransaction,false);
  f.restart();
  assert.equal((await a.portable({kind:'list'})).transfers![0].proof,preview.proof);
  apply(a,preview);
  assert.equal(a.read().library!.files![0].digest,sha(bytes));
});
