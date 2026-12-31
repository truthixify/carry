// Real HTTP/1.1 on the isolated loopback route. No authentication material,
// note content, request headers, response content or identifiers enter the report.
import {strict as assert} from 'node:assert';
import {createHash,randomUUID as id} from 'node:crypto';
import {mkdtempSync,readdirSync,statSync,rmSync} from 'node:fs';
import {request} from 'node:http';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import type {Account,Reply} from '../../lib/carry/contract.ts';
import type {SyncHint} from '../../lib/carry/apple-sync.ts';
import {seedLargeWorkspace} from './large-workspace.ts';
import {partLimit} from '../../lib/carry/offline.ts';
import {RecoveryRelay,origin} from './relay.ts';
import {sampleUser} from './devices.ts';

const root=mkdtempSync(join(tmpdir(),'carry-apple-sync-'));
const relay=new RecoveryRelay(root);
const disk=()=>readdirSync(root).reduce((n,f)=>n+statSync(join(root,f)).size,0);
const store=join(root,'accounts.sqlite');
type Cost={requests:number;payloadOut:number;payloadIn:number;httpOut:number;httpIn:number;elapsedMs:number;storageBytes:number};
const usage:Record<string,Cost>={};
function post(label:string,body:object,token?:string,hint?:SyncHint):Promise<Reply>{
  const start=performance.now(),raw=Buffer.from(JSON.stringify(body));
  return new Promise((ok,fail)=>{
    const client=request(origin+'/api/carry',{method:'POST',agent:false,headers:{
      'Content-Type':'application/json','Content-Length':raw.length,'X-Carry-Client':'native','X-Carry':'v1',
      ...(token&&{authorization:'Bearer '+token}),...(hint&&{'X-Carry-Sync':JSON.stringify(hint)})}},res=>{
      const socket=res.socket;
      const parts:Buffer[]=[];
      res.on('error',fail);
      res.on('data',b=>parts.push(b));
      res.on('end',()=>{
        const received=Buffer.concat(parts);
        const cost=usage[label]??={requests:0,payloadOut:0,payloadIn:0,httpOut:0,httpIn:0,elapsedMs:0,storageBytes:0};
        cost.requests++;
        cost.payloadOut+=raw.length;cost.payloadIn+=received.length;
        cost.httpOut+=socket.bytesWritten;cost.httpIn+=socket.bytesRead;
        cost.elapsedMs+=Math.round(performance.now()-start);cost.storageBytes=disk();
        if(res.statusCode!==200){fail(Error('HTTP '+res.statusCode+' during '+label));return;}
        try{ok(JSON.parse(received.toString()))}catch{fail(Error('JSON during '+label))}
      });
    });
    client.on('error',fail);client.setTimeout(25_000,()=>client.destroy(Error('Timeout during '+label)));
    client.end(raw);
  });
}
const sha=(data:Buffer)=>createHash('sha256').update(data).digest('hex');
function sync(a:Account):SyncHint {
  return {version:1,device:a.device,cursor:a.cursor,tag:a.syncTag,limit:2_000_000,
    recent:a.spaces.flatMap(s=>a.library?.activity.filter(x=>x.space===s.id).slice(0,1).map(row=>row.id)??[])};
}

try{
  await relay.startServiceOnly();
  const welcome=await post('setup',{action:'register',label:'iPhone',...sampleUser()});
  const token=welcome.token!,{owner,device}=welcome.data!;
  const space=id(),key=id(),block=id();
  await post('setup',{action:'space',owner,operation:id(),space,title:'Fieldwork'},token);
  const linked=await post('setup',{action:'box',space,owner,operation:id(),command:{
    kind:'connect',account:'field',purpose:'Local verification only',exportCopies:false}},token);
  const file=linked.receipt!.file!;
  assert(linked.data!.library!.box!.some(b=>b.sample&&b.file===file));
  const title='Survey',text=(v:number)=>('40 responses. Revision '+v+' ').padEnd(2000,'x');
  const saved=await post('setup',{action:'save',owner,operation:id(),note:key,space,block,title,text:text(0),base:0,blocks:[
    {id:block,kind:'text',text:text(0)},{id:id(),kind:'annotation',block,style:'citation',author:'Reader',
      text:'West',revision:1,start:0,end:2,excerpt:'40',evidence:{file,revision:'101',capturedAt:Date.now(),
        position:{kind:'cell',key:'Place',row:'West',column:'Responses'}}}]},token);
  assert.equal(saved.receipt?.revision,1);
  const initial=(await post('initial',{action:'read'},token)).data!;
  const hint=sync(initial);
  const seen=new Set<string>();
  let last={};
  for(let i=1;i<=31;i++) {
    const write={action:'save',owner,operation:id(),space,note:key,base:i,block,title,text:text(i)};
    assert.equal(write.text.length,2000);seen.add(write.text);
    const reply=await post(i===31?'lastEdit':'firstThirty',write,token,hint);
    assert.equal(reply.receipt?.revision,i+1);
    const change=reply.sync!;
    assert.equal(change.notes.length,1);
    assert(!change.replace,'A paragraph edit unexpectedly changed the source catalog');
    assert.equal(change.notes[0].blocks[0].text,write.text);
    const events=change.activity!;
    assert(events.some(e=>e.id===write.operation));
    hint.cursor=change.cursor;hint.tag=change.tag;hint.recent=[events[0].id];
    last=write;
  }
  assert.equal(seen.size,31);
  const full=(await post('sameEditFullResponse',last,token)).data!;
  assert.equal(full.notes[0].revision,32);
  assert.equal(full.library?.activity.length,30);
  assert(!full.library!.activity.find(e=>e.id===saved.receipt!.operation));
  for(let i=0;i<120;i++) {
    const check=await post('unchanged',{action:'read',cursor:hint.cursor},token,hint);
    assert.deepEqual(check,{unchanged:true});
  }
  const catchup=await post('catchUp',{action:'read',cursor:initial.cursor},token,sync(initial));
  assert.equal(catchup.sync?.notes.length,1);
  assert.equal(catchup.sync!.notes[0].revision,32);
  const first=await post('historyRecent',{action:'history',note:key},token);
  assert.equal(first.history?.length,25);
  const earlier=await post('historyEarlier',{action:'history',note:key,before:first.history!.at(-1)!.revision},token);
  assert.equal(earlier.history?.length,7);
  const original=earlier.history!.at(-1)!;
  assert.equal(original.revision,1);
  const citation=original.blocks[1].evidence as {file:string;revision:string};
  assert.equal(citation.file,file);assert.equal(citation.revision,'101');
  const source=await post('citedFile',{action:'readSource',owner,space,file,revision:citation.revision,include:'details'},token);
  assert.equal(source.sourceFile?.meta.revision,'101');
  assert.equal(source.sourceFile?.details?.rows?.[0][1],'40');

  const data=Buffer.from('Observe the bank.\n'.repeat(24_000));
  const transfer=id(),clip=id(),metadata={title:'Readings',space,capturedAt:Date.now(),origin:'picked',text:'',
    file:{name:'Readings.txt',bytes:data.length,sha256:sha(data)}};
  const upload=(command:object)=>({action:'uploadClip',owner,device,transfer,clip,command});
  const begin=upload({kind:'begin',metadata});
  const part=(offset:number)=>{
    const bytes=data.subarray(offset,offset+partLimit);
    return upload({kind:'part',offset,data:bytes.toString('base64'),hash:sha(bytes)});
  };
  assert.equal((await post('uploadBefore',begin,token)).upload?.offset,0);
  await post('uploadBefore',part(0),token);
  await relay.restart();
  const status=(await post('uploadResume',begin,token)).upload!;
  assert.equal(status.offset,partLimit);assert.equal(status.prefix,sha(data.subarray(0,status.offset)));
  let count=status.offset;
  while(count<data.length)count=(await post('uploadRemainder',part(count),token)).upload!.offset;
  assert.equal(count,data.length);
  const accepted=await post('uploadCommit',upload({kind:'finish',metadata}),token);
  const confirmed=await post('uploadCheck',begin,token);
  assert.deepEqual(confirmed.receipt,accepted.receipt);
  assert.equal(confirmed.data?.library?.captures?.length,1);
  const next=await post('setup',{action:'register',label:'iPad',...sampleUser()});
  await seedLargeWorkspace(store,next.data!);
  const old=sync(next.data!);
  const offered=await post('largeOffer',{action:'read',cursor:old.cursor},next.token,old);
  assert(offered.syncOffer&&offered.syncOffer.bytes>old.limit);
  old.limit=offered.syncOffer.bytes;
  const all=await post('largeRead',{action:'read',cursor:old.cursor},next.token,old);
  assert.equal(all.sync?.notes.length,1000);
  assert.equal(all.sync!.replace!.spaces.reduce((total,s)=>total+s.organization!.tasks.length,0),10000);
  assert.equal(all.sync!.replace!.library?.files?.length,100);
  assert.equal(all.sync!.replace!.spaces.length,10);
  const account=(await post('largeLegacy',{action:'read'},next.token)).data!;
  const sample=account.notes.find(n=>n.revision===100)!;
  const request={action:'save',owner:account.owner,operation:id(),space:sample.space,note:sample.id,
    base:sample.revision,block:sample.blocks[0].id,title:sample.title,text:'Updated passage'};
  const subset=await post('largeSingleEdit',request,next.token,sync(account));
  assert.equal(subset.sync?.notes.length,1);
  assert.equal(subset.sync?.notes[0].revision,101);
  assert(!subset.sync?.replace);
  assert.equal(subset.sync?.activity?.length,1);
  const stale=sync(account);
  stale.cursor=id()+'.0';
  const offer=await post('expiredOffer',{action:'read',cursor:stale.cursor},next.token,stale);
  assert.equal(offer.syncOffer?.full,true);
  const fresh=await post('expiredFull',{action:'read',cursor:stale.cursor},next.token,{...stale,limit:offer.syncOffer!.bytes});
  assert.equal(fresh.data?.notes.length,1000);
  assert.equal(fresh.data!.notes.find(n=>n.id===sample.id)?.revision,101);
  assert(usage.largeSingleEdit.httpIn<usage.largeLegacy.httpIn/100);
  assert(usage.lastEdit.httpIn<usage.sameEditFullResponse.httpIn);
  console.log(JSON.stringify(usage,null,2));
}finally {
  await relay.close();
  rmSync(root,{recursive:true,force:true});
}
