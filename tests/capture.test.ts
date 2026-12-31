import { strict as assert } from 'node:assert';
import test,{type TestContext} from 'node:test';
import { randomUUID as id } from 'node:crypto';
import { firstText } from '../lib/carry/contract.ts';
import type { ClipBody,ClipRequest } from '../lib/carry/capture.ts';
import { projectNotes } from '../lib/carry/projects.ts';
import { fixture } from './workspace-fixture.ts';
import { fieldFiles,silence } from './source-files.ts';
import { page } from './paper-fixture.ts';

const file=(name:string,bytes:Buffer):ClipBody=>({kind:'file',text:'Captured at noon.',
  original:{name,bytes:bytes.length,data:bytes.toString('base64')}});
function setup(t:TestContext) {
  const f=fixture(t),a=f.device('iPhone'),b=f.device('Web'),other=f.device('iPhone','different-reader');
  const west=a.create(),east=a.create();
  const clip=id(),arg={action:'clip' as const,owner:a.owner,clip};
  const command=(command:ClipRequest['command'],key:string=clip):ClipRequest=>({...arg,operation:id(),clip:key,command});
  const stamp=Date.now()-120_000;
  const capture=(body:ClipBody,space?:string,key?:string)=>command({kind:'capture',title:'',origin:'shared',
    capturedAt:stamp,body,space},key);
  const put=(space=west,key=clip)=>command({kind:'file',space},key);
  const get=(key=clip)=>b.send({action:'readClip',owner:b.owner,clip:key}).clip!;
  return {f,a,b,other,west,east,clip,command,capture,stamp,put,get};
}

test('owner-only clip is absent from projects, exports, sources and another account until one explicit filing',async t=>{
  const {f,a,b,other,west,east,clip,capture,stamp,put,get}=setup(t);
  const text='A peregrine overhead.';
  const input=capture({kind:'text',text});
  const receipt=(await a.clip(input)).receipt;
  f.restart();
  assert.deepEqual((await a.clip(input)).receipt,receipt);
  assert.equal(get().body.text,text);
  assert.equal(get().meta.capturedAt,stamp);
  assert.equal(get().meta.device,'iPhone');
  assert.equal(b.read().library!.captures!.length,1);
  assert.equal(b.read().library!.activity.filter(e=>e.label.includes('capture')).length,0);
  for(const space of b.read().spaces) {
    assert.equal(projectNotes(b.read(),space,'peregrine').length,0);
    const {cursor,proof}=b.inspect(space.id,'export');
    const result=b.send({action:'exportProject',owner:b.owner,space:space.id,cursor,proof});
    assert(!JSON.stringify(result).includes(text));
    assert.deepEqual(b.send({action:'findSources',owner:a.owner,space:space.id,query:'peregrine'}).matches,[]);
  }
  assert(!JSON.stringify(other.read()).includes('peregrine'));
  assert.throws(()=>other.send({action:'readClip',owner:other.owner,clip}),/unavailable/);
  assert.throws(()=>other.send({...put(),owner:other.owner}),/unavailable/);
  const save=put(west);
  const first=b.send(save);
  f.restart();
  assert.deepEqual(a.send(save).receipt,first.receipt);
  assert.equal(a.send(put(west)).receipt!.note,first.receipt!.note);
  assert.throws(()=>b.send(put(east)),/workspace changed/i);
  assert.throws(()=>get(),/unavailable/);
  const now=b.read();
  assert.equal(now.notes.length,1);
  assert.equal(firstText(now.notes[0]),text);
  assert.equal(now.notes[0].space,west);
  assert.equal(now.library!.captures![0].space,west);
  assert.equal(now.library!.activity.filter(e=>e.label==='Filed a private capture').length,1);
  a.remove(west,now.notes[0].id);
  assert.throws(()=>b.send(put()),/workspace changed/i);
  assert.equal(b.read().notes.length,0);
});

test('a failed file transfer rolls back the project and keeps the only private copy through restart',async t=>{
  const {f,a,b,west,clip,capture,put,get}=setup(t);
  const bytes=Buffer.from('Wet reeds in November.');
  const input=capture(file('visit.md',bytes));
  await a.clip(input);
  const keep=get();
  assert.equal(keep.meta.name,'visit.md');
  assert.equal(a.read().library!.files,undefined);
  assert(!JSON.stringify(a.read()).includes(bytes.toString('base64')));
  const save=put();
  a.archive(west);
  assert.throws(()=>b.send(save),/archive/i);
  a.organize(west,{kind:'restore'});
  f.db.db.exec("CREATE TRIGGER stop_filing BEFORE INSERT ON notes BEGIN SELECT RAISE(ABORT,'Interrupted test write'); END");
  assert.throws(()=>b.send(save),/Interrupted test write/);
  f.db.db.exec('DROP TRIGGER stop_filing');
  f.restart();
  assert.deepEqual(get(),keep);
  assert.equal(b.read().library!.files,undefined);
  const {receipt}=a.send(save);
  assert.equal(receipt!.clip,clip);
  const original=a.send({action:'readSource',owner:a.owner,space:west,file:receipt!.file!,include:'original'}).sourceFile!;
  assert.equal(original.data,bytes.toString('base64'));
  assert.equal(b.send(put()).receipt!.note,receipt!.note);
  assert.equal(b.read().library!.files!.length,1);
  assert.equal(f.db.one<{n:number}>('SELECT count(*) n FROM captures WHERE original IS NOT NULL')!.n,0);
});

test('links, original ink, photo and audio preserve format, time and scope in direct and delayed captures',async t=>{
  const {a,b,west,get,capture,put}=setup(t);
  const image=(await fieldFiles())['bank.png'];
  assert(image);
  const sheet=page(1);
  const link={kind:'link',url:'https://example.org/water',text:'Appendix'} as const;
  const inputs:[ClipBody,string][]=[[link,'link'],[{kind:'ink',sheet,text:''},'ink'],
    [file('river.png',image),'photo'],[file('silence.wav',silence()),'audio']];
  for(const [index,[body,kind]] of inputs.entries()) {
    const key=id(),direct=index%2===0;
    const result=await a.clip(capture(body,direct?west:undefined,key));
    if(!direct) assert.equal(get(key).meta.kind,kind);
    const saved=direct?result:b.send(put(west,key));
    const note=saved.data!.notes.find(n=>n.id===saved.receipt!.note)!;
    assert.equal(note.space,west);
    if(kind==='ink') assert.deepEqual(note.pages,[sheet]);
    else if(kind==='link') assert.equal(note.blocks[1].url,link.url);
    else {
      const data=b.send({action:'readSource',owner:b.owner,space:west,file:saved.receipt!.file!,include:'original'}).sourceFile!;
      assert.equal(data.meta.kind,kind);
      if(body.kind==='file') assert.equal(data.data,body.original.data);
    }
  }
  assert.equal(a.read().notes.length,4);
  assert.equal(b.read().library!.captures!.length,4);
});

test('a delete is stable under replay and an invalid link or interrupted original never enters a project',async t=>{
  const {a,b,west,capture,command,get}=setup(t);
  await assert.rejects(a.clip(capture({kind:'link',url:'file:///draft',text:''})),/HTTP/);
  const bad=file('notes.txt',Buffer.from('short'));
  if(bad.kind==='file') bad.original.bytes+=10;
  await assert.rejects(a.clip(capture(bad,west)),/intact/);
  const saved=capture({kind:'text',text:'Private thought.'});
  await a.clip(saved);
  const remove=command({kind:'delete'});
  const result=b.send(remove);
  assert.deepEqual(b.send(remove).receipt,result.receipt);
  await a.clip(saved);
  assert.throws(()=>get(),/unavailable/);
  assert(!JSON.stringify(b.read()).includes('Private thought'));
  assert.equal(a.read().notes.length,0);
});

test('filing an answer binds one active task to its project and detaches it without losing the answer',async t=>{
  const {f,a,b,west,east,clip,command,other}=setup(t);
  const task={id:id(),title:'Record observations',done:false};
  a.organize(west,{kind:'task',task});
  const plan={kind:'capture' as const,body:file('observation.wav',silence()),title:'River answer',origin:'microphone' as const,
    capturedAt:Date.now(),task:task.id};
  await assert.rejects(a.clip(command({...plan,space:east})),/task is unavailable/);
  await assert.rejects(a.clip(command(plan)),/Choose a project/);
  assert.equal(a.read().library!.captures,undefined);
  assert.ok(!f.db.one('SELECT 1 FROM captures WHERE owner=? AND id=?',a.owner,clip));
  const create=command({...plan,space:west});
  const filed=(await a.clip(create)).receipt!;
  assert.equal((await a.clip(create)).receipt!.note,filed.note);
  const answer=b.read().library!.captures!.find(c=>c.id===clip)!;
  assert.equal(answer.note,filed.note);
  assert.equal(answer.task,task.id);
  assert.equal(answer.space,west);
  assert.ok(!JSON.stringify(other.read()).includes(clip));
  a.organize(west,{kind:'dropTask',task:task.id});
  a.organize(west,{kind:'task',task});
  const removed=b.read().library!.captures!.find(c=>c.id===clip)!;
  assert.equal(removed.task,undefined);
  assert.equal(removed.note,filed.note);
});
