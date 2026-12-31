import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id,randomBytes,createHash} from 'node:crypto';
import {fromBufferPromise} from 'yauzl';
import {fixture} from './workspace-fixture.ts';
import {silence} from './source-files.ts';
import {page} from './paper-fixture.ts';
import {accountAction} from '../lib/carry/account-store.ts';
import {workOSLogin} from '../lib/carry/identity.ts';
import type {AccountChange,PersonalCopy} from '../lib/carry/settings.ts';
import {request} from '../lib/carry/contract.ts';
import {calculate,template} from '../lib/carry/switchbook.ts';
import type {Archive} from '../lib/carry/archive.ts';

const hash=(data:Uint8Array)=>createHash('sha256').update(data).digest('hex');
// Independent reader. No Carry importer, project model or ZIP helpers.
async function inspect(bytes:Buffer){
  const zip=await fromBufferPromise(bytes,{lazyEntries:true});
  const files:Archive=new Map();
  for await(const entry of zip.eachEntry()){
    const chunks:Buffer[]=[];
    const stream=await zip.openReadStreamPromise(entry);
    for await(const chunk of stream)chunks.push(chunk);
    assert(!files.has(entry.fileName));
    files.set(entry.fileName,Buffer.concat(chunks));
  }
  const get=(name:string)=>JSON.parse(files.get(name)!.toString());
  const inventory=get('inventory.json');
  assert.equal(inventory.files.length+1,files.size);
  for(const item of inventory.files){
    const data=files.get(item.path)!;
    assert.equal(data.length,item.bytes);
    assert.equal(hash(data),item.sha256);
  }
  return {files,inventory,get};
}
function setup(t:TestContext){
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),guest=f.device('iPad','outside');
  const owner=phone.owner;
  const session=(subject='invented-1',at=Date.now())=>workOSLogin(f.db,{subject,name:'Invented',providerSession:id(),authenticatedAt:at},'iPhone');
  const fresh=session();
  const act=(change:AccountChange,token=fresh)=>{
    const input=request.parse({action:'account',change});
    assert.equal(input.action,'account');
    return accountAction(f.db,'workos',token,input.change).reply;
  };
  const info=()=>act({kind:'read'}).accountInfo!;
  const space=phone.create(),other=phone.create(id(),'Unselected pool');
  const make=(extra:Partial<Extract<AccountChange,{kind:'personalCopy'}>>={},token=fresh)=>
    act({kind:'personalCopy',owner,spaces:[space],revision:info().revision,history:true,audio:true,inbox:true,...extra},token).personalCopy!;
  const part=(copy:PersonalCopy,offset=0,token=fresh)=>act({kind:'copyBytes',owner,copy:copy.id,offset},token).personalPart!;
  const download=(copy:PersonalCopy)=>{
    let offset=0;
    const chunks=[];
    for(;;){
      const chunk=part(copy,offset);
      const data=Buffer.from(chunk.data,'base64');
      assert(data.length>0);
      chunks.push(data);
      offset+=data.length;
      assert.equal(chunk.offset,offset);
      if(chunk.done)break;
    }
    const bytes=Buffer.concat(chunks);
    assert.equal(bytes.length,copy.bytes);
    assert.equal(hash(bytes),copy.digest);
    return bytes;
  };
  return {f,phone,pad,guest,space,owner,other,session,fresh,act,info,make,part,download};
}
test('the inventory opens independently with ink, annotation, file bytes, dated note history, schedule, audio and controls',async t=>{
  const s=setup(t),{owner,space,phone,guest}=s;
  const phrase='River showed 8 marks.';
  const n=phone.write(space,phrase);
  const sheet=page(1);
  phone.send({...n,...phone.mutation(),base:1,commands:['edit'],pages:[sheet],
    blocks:[{id:n.block,kind:'text',text:phrase},{kind:'annotation',id:id(),style:'question',text:'Which day?',
      block:n.block,start:0,end:5,revision:1,excerpt:'River'}]});
  const actual=phone.read().notes.find(a=>a.id===n.note)!;
  const wrong=guest.create(space,'Other owner');
  guest.write(wrong,'Never combine samples.');
  phone.write(s.other,'Keep this private.');
  const archived=phone.create();
  phone.write(archived,'Closed private title');
  phone.archive(archived);
  const audio=silence();
  await phone.clip({...phone.mutation(),action:'clip',clip:id(),command:{kind:'capture',capturedAt:Date.now(),title:'Test sound',
    origin:'microphone',body:{kind:'file',text:'Morning',original:{name:'clip.wav',bytes:audio.length,data:audio.toString('base64')}}}});
  const text=Buffer.from('Attached observations.');
  await phone.upload({...phone.mutation(),action:'importSource',space,file:id(),name:'reading.txt',bytes:text.length,data:text.toString('base64')});
  phone.send({...phone.mutation(),action:'calendar',command:{kind:'set',id:id(),space,index:0,version:0,scope:'series',value:{
    kind:'class',title:'Field period',goal:'Revisit',start:{day:'2028-02-29',zone:'UTC',minute:560},priority:1,
    minutes:55,estimate:95,fixed:true,split:false,reminders:[],needs:[],private:false}}});
  const book=template('training');
  const saved={action:'tool' as const,owner,space,tool:id(),operation:id(),device:phone.read().device,
    sources:[{note:n.note,revision:2}],reason:'Read only',kind:'preview' as const,book,expected:calculate(book),rule:0,version:0};
  phone.send(saved);
  const copy=s.make();
  assert.deepEqual([copy.projects,copy.notes,copy.versions,copy.originals,copy.recordings,copy.pages,copy.tools],[1,1,2,2,1,1,1]);
  s.f.restart();
  const {inventory,files,get}=await inspect(s.download(copy));
  const manifest=inventory.projects[0];
  assert.equal(manifest.counts.annotations,1);
  assert.equal(manifest.counts.latestNote,actual.updatedAt);
  assert.equal(manifest.counts.pages,1);
  assert.equal(manifest.counts.calendar,1);
  assert.equal(manifest.counts.tools,1);
  assert.equal(manifest.counts.recordings,0);
  assert.deepEqual(copy.inventory,{revision:inventory.revision,includes:inventory.includes,
    projects:[{id:space,counts:manifest.counts}],unfiled:inventory.unfiled});
  assert.deepEqual(inventory.unfiled,{items:1,originals:1,recordings:1});
  assert(!JSON.stringify(copy.inventory).includes(phrase));
  const content=get(manifest.path);
  const note=content.notes[0],version=note.versions[1];
  assert.equal(note.id,n.note);assert.equal(version.updatedAt,actual.updatedAt);assert.equal(version.revision,2);
  assert.equal(version.blocks[1].excerpt,'River');
  assert.match(files.get(version.plain.path)!.toString(),/Which day/);
  assert.deepEqual(files.get(version.pages[0].ink.path),Buffer.from(sheet.drawing,'base64'));
  assert.deepEqual(files.get(version.pages[0].image.path),Buffer.from(sheet.preview,'base64'));
  assert.deepEqual(files.get(content.originals[0].path),text);
  assert.equal(content.calendar[0].segments[0].value.title,'Field period');
  assert.equal(content.tools[0].history[0].operation,saved.operation);
  const account=get(inventory.profile.path);
  assert.deepEqual(files.get(account.inbox[0].body.original.path),audio);
  assert.equal(account.memory.paused,phone.read().library?.memory?.paused??false);
  const all=Buffer.concat([...files.values()]).toString();
  for(const text of ['Never combine','Keep this private','Unselected pool','Closed private','provider_session',s.fresh,'removal_checks'])assert(!all.includes(text));
  const current=s.make({history:false,audio:false});
  assert.equal(current.recordings,0);assert.equal(current.versions,1);
  assert(current.omissions.some(o=>o.reason==='Unfiled recordings'));
  const trimmed=await inspect(s.download(current));
  assert(![...trimmed.files.keys()].some(name=>name.endsWith('.wav')));
});
test('same owner and fresh device required, then reject edits, sign-out and stale downloads even on a matching project ID',t=>{
  const s=setup(t);
  const old=s.session('invented-1',Date.now()-305000),same=s.session(),other=s.session('outside');
  s.phone.write(s.space,'Example.');
  assert.throws(()=>s.make({},old),{code:'verify'});
  assert.throws(()=>s.make({},other),{code:'wrong_owner'});
  assert.throws(()=>s.make({spaces:[s.guest.create()]}));
  assert.throws(()=>s.make({spaces:[s.space,s.space]}));
  const a=s.make();
  assert.throws(()=>s.part(a,0,same),{code:'copy_stale'});
  assert.throws(()=>s.part(a,0,other),{code:'wrong_owner'});
  s.act({kind:'discardCopy',owner:s.owner,copy:a.id},same);
  assert(s.part(a).done);
  const before=s.info().revision;
  s.pad.write(s.space,'Updated from another device.');
  assert.throws(()=>s.part(a),{code:'copy_stale'});
  assert.throws(()=>s.make({revision:before}),{code:'changed'});
  const b=s.make();
  s.act({kind:'discardCopy',owner:s.owner,copy:b.id});
  assert.throws(()=>s.part(b),{code:'copy_stale'});
  const c=s.make();
  s.f.db.run('UPDATE personal_copies SET expires=0 WHERE id=?',c.id);
  assert.throws(()=>s.part(c),{code:'copy_stale'});
  const d=s.make();
  s.phone.send({action:'revoke',device:s.info().device,owner:s.owner});
  assert.throws(()=>s.part(d),{code:'signed_out'});
  assert.equal(s.f.db.all('SELECT 1 FROM personal_copies').length,0);
});
test('an interrupted multi-part archive can resume on the same verified device and cannot continue after closure',async t=>{
  const s=setup(t),audio=silence(110);
  randomBytes(audio.length-44).copy(audio,44);
  await s.phone.clip({...s.phone.mutation(),action:'clip',clip:id(),command:{kind:'capture',capturedAt:Date.now(),title:'Long sound',
    origin:'microphone',body:{kind:'file',text:'',original:{name:'lesson.wav',bytes:audio.length,data:audio.toString('base64')}}}});
  const a=s.make(),part=s.part(a);
  assert(!part.done);
  s.f.restart();
  assert.deepEqual(s.part(a),part);
  assert(s.part(a,part.offset).offset>part.offset);
  assert.equal((await inspect(s.download(a))).inventory.summary.recordings,1);
  s.phone.archive(s.space);
  assert.throws(()=>s.part(a,part.offset),{code:'copy_stale'});
  assert.throws(()=>s.make());
});

test('the in-app inventory accounts for each selected project and unfiled original exactly once',async t=>{
  const s=setup(t);
  const n=s.phone.write(s.space,'Original survey.');
  s.phone.send({...n,...s.phone.mutation(),text:'Updated survey.',base:1});
  s.pad.write(s.other,'Second project');
  const empty=s.phone.create(),excluded=s.phone.create();
  s.phone.write(excluded,'Separate inventory');
  const spaces=[s.other,empty,s.space];
  const copy=s.make({spaces,history:false,audio:false,inbox:false});
  const {inventory}=await inspect(s.download(copy));
  assert.deepEqual(copy.inventory?.projects.map(p=>p.id),spaces);
  assert.deepEqual(copy.inventory?.projects.map(p=>p.counts.notes),[1,0,1]);
  assert.deepEqual(copy.inventory?.projects.map(p=>p.counts.versions),[1,0,1]);
  assert.equal(copy.inventory?.projects[1].counts.latestNote,undefined);
  assert.deepEqual(copy.inventory?.includes,{history:false,audio:false,inbox:false});
  assert.deepEqual(copy.inventory?.unfiled,{items:0,originals:0,recordings:0});
  for(const [i,p] of copy.inventory!.projects.entries()){
    assert.equal(inventory.projects[i].id,p.id);
    assert.deepEqual(inventory.projects[i].counts,p.counts);
  }
  assert(!JSON.stringify(copy.inventory).includes(excluded));
  assert.deepEqual(s.make({spaces:[]}).inventory?.projects,[]);
});
