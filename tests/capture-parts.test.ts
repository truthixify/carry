import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomUUID as id} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import {workOSLogin} from '../lib/carry/identity.ts';
import {uploadRequest,type UploadRequest} from '../lib/carry/capture.ts';
import {stageUpload} from '../lib/carry/upload-store.ts';
import {partLimit} from '../lib/carry/offline.ts';
import {prepareClip} from '../lib/carry/capture-store.ts';
import {execute} from '../lib/carry/workspace.ts';
const hash=(v:Buffer)=>createHash('sha256').update(v).digest('hex');
function upload(t:TestContext) {
  const f=fixture(t),pad=f.device('iPad');
  const token=workOSLogin(f.db,{subject:'invented-1',name:'Reader',providerSession:id()},'iPhone');
  const {owner,device}=execute(f.db,'workos',token,{action:'read'}).reply.data!;
  const space=pad.create(),clip=id(),transfer=id();
  const data=Buffer.from('The river turns west.\n'.repeat(20240));
  const metadata={title:'Measuring',origin:'picked' as const,capturedAt:Date.now(),text:'Readings',space,
    file:{name:'Survey.txt',bytes:data.length,sha256:hash(data)}};
  const input=(command:UploadRequest['command'])=>uploadRequest.parse({action:'uploadClip',owner,device,transfer,clip,command});
  const send=(command:UploadRequest['command'])=>stageUpload(f.db,'workos',token,input(command));
  const start={kind:'begin' as const,metadata};
  const status=(c:UploadRequest['command'])=>{
    const r=send(c);assert('status' in r);
    return r.status;
  };
  const part=(offset:number)=>{
    const b=data.subarray(offset,offset+partLimit);
    return {kind:'part' as const,offset,hash:hash(b),data:b.toString('base64')};
  };
  const finish={kind:'finish' as const,metadata};
  const commit=async()=>{
    const step=send(finish);assert('request' in step);
    const inspection=await prepareClip(f.db,'workos',token,step.request);
    return ()=>execute(f.db,'workos',token,step.request,inspection,step.lock).reply;
  };
  const all=()=>{status(start);for(let n=0;n<data.length;n+=partLimit)status(part(n));};
  return {f,pad,owner,device,clip,transfer,data,part,metadata,status,start,send,commit,all,space,finish,input};
}
test('a verified boundary survives process restart, duplicate slices and a lost final response',async t=>{
  const {f,pad,owner,data,part,metadata,status,start,send,commit,transfer,clip}=upload(t);
  assert.equal(status(start).offset,0);
  assert.throws(()=>send(part(partLimit)));
  const saved=status(part(0));
  assert.equal(saved.offset,partLimit);
  assert.deepEqual(status(part(0)),saved);
  assert.throws(()=>send({...part(0),hash:'f'.repeat(64)}));
  assert.throws(()=>send({kind:'begin',metadata:{...metadata,title:'Different'}}));
  f.restart();
  assert.deepEqual(status(start),saved);
  assert.equal(saved.prefix,hash(data.subarray(0,partLimit)));
  assert.throws(()=>send({kind:'finish',metadata}));
  for(let at=saved.offset;at<data.length;at+=partLimit)status(part(at));
  const first=await commit(),second=await commit();
  const result=first();
  assert.deepEqual(second().receipt,result.receipt);
  assert.equal(result.receipt?.operation,transfer);
  assert.equal(result.receipt?.clip,clip);
  assert.equal(f.db.all('SELECT * FROM capture_parts').length,0);
  f.restart();
  const recovered=send(start);assert('accepted' in recovered);
  assert.deepEqual(recovered.accepted,result.receipt);
  assert.equal(pad.read().notes.length,1);
  assert.equal(pad.read().library?.captures?.length,1);
  const item=pad.send({action:'readSource',owner,space:metadata.space,file:result.receipt!.file!,include:'original'});
  assert.equal(item.sourceFile?.data,data.toString('base64'));
});
test('discard during inspection rolls back parent note, capture, file and receipt',async t=>{
  const {f,pad,commit,all,send}=upload(t);
  all();
  const deliver=await commit();
  send({kind:'discard'});
  assert.throws(deliver);
  assert.equal(pad.read().notes.length,0);
  for(const table of ['capture_parts','capture_uploads','capture_receipts','captures','source_files'])
    assert.equal(f.db.all('SELECT * FROM '+table).length,0);
});
test('each part checks the current device and space, including expired, closed and revoked transfers',t=>{
  const {f,pad,start,part,space,send,status,owner,device,input}=upload(t);
  status(start);status(part(0));
  const other=workOSLogin(f.db,{subject:'other',name:'Other',providerSession:id()},'iPhone');
  assert.throws(()=>stageUpload(f.db,'workos',other,input(start)));
  const same=workOSLogin(f.db,{subject:'invented-1',name:'Reader',providerSession:id()},'iPad');
  assert.throws(()=>stageUpload(f.db,'workos',same,input(start)));
  f.db.run('UPDATE capture_uploads SET expires=1');
  assert.throws(()=>send(part(partLimit)));
  assert.equal(status(start).offset,0);
  status(part(0));
  pad.archive(space);
  assert.throws(()=>send(part(partLimit)));
  const live=pad.create();
  assert(pad.write(live,'Still writable'));
  pad.send({owner,action:'revoke',device});
  assert.equal(f.db.all('SELECT * FROM capture_parts').length,0);
  assert.throws(()=>send(start));
});

test('release competes with the inspected upload without undoing an accepted file',async t=>{
  const {f,pad,transfer,data,send,commit,all}=upload(t);
  const release=()=>{
    const row=f.db.one<{stamp:string}>('SELECT stamp FROM capture_uploads WHERE transfer=?',transfer)!;
    return {kind:'release' as const,stamp:row.stamp,received:data.length};
  };
  all();
  const interrupted=await commit();
  send(release());
  assert.throws(interrupted);
  assert.equal(pad.read().notes.length,0);
  all();
  const pending=release();
  const accepted=(await commit())();
  assert(accepted.receipt?.file);
  assert.throws(()=>send(pending),{code:'changed'});
  assert.equal(pad.read().notes.length,1);
  assert.equal(pad.read().library?.captures?.length,1);
  assert.equal(pad.read().library?.files?.[0].digest,hash(data));
});
