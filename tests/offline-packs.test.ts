import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {createHash,randomUUID as id} from 'node:crypto';
import {fixture} from './workspace-fixture.ts';
import {partLimit,type FilePartRequest,type PackReport} from '../lib/carry/offline.ts';
const hash=(bytes:Buffer)=>createHash('sha256').update(bytes).digest('hex');

async function trip(t:TestContext) {
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),space=pad.create();
  const bytes=Buffer.from('Measure the river.\n'.repeat(23000));
  const file=id(),digest=hash(bytes),owner=phone.owner;
  const upload=await pad.upload({...pad.mutation(),action:'importSource',space,file,name:'measures.txt',
    bytes:bytes.length,sha256:digest,data:bytes.toString('base64')});
  const revision=upload.receipt!.fileRevision!;
  const note=phone.write(space,'Work out the slope.','Practice').note;
  const device=phone.read().device;
  const part=(offset:number):FilePartRequest=>({action:'filePart',owner,space,file,revision,digest,offset,length:Math.min(partLimit,bytes.length-offset)});
  const report:PackReport={action:'reportPack',owner,space,pack:id(),device,note,revision:1,state:'ready',sequence:1};
  return {f,phone,pad,bytes,digest,part,report,device,owner,space};
}
test('bounded downloads resume from two checked slices and verify the exact revision after restart',async t=>{
  const {f,phone,pad,part,bytes,digest}=await trip(t);
  const chunks:Buffer[]=[];
  let offset=0;
  while(offset<bytes.length) {
    const request=part(offset);
    const response=phone.send(request).filePart!;
    assert.equal(response.offset,offset);
    assert.equal(response.revision,request.revision);
    const raw=Buffer.from(response.data,'base64');
    assert.equal(raw.length,request.length);
    assert.equal(hash(raw),response.hash);
    assert.equal(response.total,bytes.length);
    assert(Buffer.byteLength(JSON.stringify(response))+Buffer.byteLength(JSON.stringify(request))<=4*Math.ceil(raw.length/3)+4096);
    chunks.push(raw);offset+=raw.length;
    if(chunks.length===2)f.restart();
  }
  assert.equal(chunks.length,3);
  assert.equal(hash(Buffer.concat(chunks)),digest);
  assert.throws(()=>pad.send({...part(0),length:partLimit+1}));
  assert.throws(()=>pad.send({...part(0),offset:-1}));
  assert.throws(()=>pad.send({...part(0),digest:'a'.repeat(64)}));
  assert.throws(()=>pad.send({...part(0),revision:'9000'}));
  assert.throws(()=>f.device('iPad','stranger').send(part(0)));
  assert.throws(()=>pad.send({...part(0),space:pad.create()}));
});
test('device reports are advisory, scoped, idempotent and removed with the device',async t=>{
  const {phone,pad,f,owner,report,device}=await trip(t);
  const accepted=phone.send(report).packStatus!;
  assert.equal(accepted.device,device);
  assert.throws(()=>pad.send(report));
  assert.throws(()=>phone.send({...report,revision:900}));
  f.restart();
  assert.deepEqual(phone.send(report).packStatus,accepted);
  assert.deepEqual(pad.read().library?.packs,[accepted]);
  const failure=phone.send({...report,state:'incomplete',sequence:2}).packStatus!;
  assert.equal(failure.state,'incomplete');
  assert.throws(()=>phone.send(report));
  assert.equal(f.device('iPad','unrelated').read().library?.packs,undefined);
  pad.send({owner,action:'revoke',device});
  assert.equal(pad.read().library?.packs,undefined);
  assert.throws(()=>phone.send(report));
});
test('clearing a pack leaves the original reading and note intact',async t=>{
  const {phone,pad,report,part}=await trip(t);
  phone.send(report);
  phone.send({...report,state:'removed',sequence:2});
  assert.throws(()=>phone.send({...report,sequence:3}));
  const account=pad.read();
  assert.equal(account.library?.packs,undefined);
  assert(account.notes.some(n=>n.id===report.note));
  assert(pad.send(part(0)).filePart);
});
