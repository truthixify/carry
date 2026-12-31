import test from 'node:test';
import { strict as assert } from 'node:assert';
import { randomUUID as id } from 'node:crypto';
import { createHash } from 'node:crypto';
import { fixture } from './workspace-fixture.ts';
import { fieldFiles } from './source-files.ts';
import { type SourceFile, type SourceImport, type SourceRead, linkedFile, maxFileBytes } from '../lib/carry/sources.ts';
import { fileBlock } from '../lib/carry/sources.ts';

type Client=ReturnType<ReturnType<typeof fixture>['device']>;
const encode=(content:string|Buffer)=>Buffer.from(content).toString('base64');
function upload(a:Client,space:string,name:string,body:string|Buffer,old?:SourceFile):SourceImport {
  return {action:'importSource',...a.mutation(),space,file:old?.file??id(),previous:old?.revision,name,bytes:Buffer.byteLength(body),data:encode(body)};
}
function read(a:Client,m:{file:string;space:string},include:SourceRead['include']='details',revision?:string) {
  return a.send({action:'readSource',owner:a.owner,space:m.space,file:m.file,revision,include}).sourceFile!;
}
function find(a:Client,space:string,query:string) {
  return a.send({action:'findSources',owner:a.owner,space,query}).matches!;
}

test('keep original bytes, searchable locations, encoding, scanned page, quoted cells and playback metadata separate',async t=>{
  const f=fixture(t),a=f.device(),b=f.device('iPhone'),p=a.create();
  const files=await fieldFiles();
  for(const [name,bytes] of Object.entries(files)) {
    const request=upload(a,p,name,bytes);
    const reply=await a.upload(request);
    assert.equal(reply.receipt?.file,request.file);
    assert.equal(reply.receipt!.fileRevision,'1');
    const latest=reply.data!.library!.files![0];
    assert.equal(latest.bytes,bytes.length);
    assert.equal(latest.digest,createHash('sha256').update(bytes).digest('hex'));
    assert.equal(latest.versions,1);
    assert.equal(read(b,latest,'original').data,encode(bytes));
    const view=read(b,latest);
    assert(!view.data);
    const d=view.details!;
    if(d.kind==='text') {
      assert.equal(d.locations[1].label,'Line 2');assert.equal(d.locations[1].text,'Water was clear.');
    } else if(d.kind==='markdown') {
      assert.equal(d.encoding,'utf-16le');assert.equal(d.locations[3].heading,'Findings');
    } else if(d.kind==='csv') {
      assert.deepEqual(d.headers,['Place','Total','Notes']);
      assert.deepEqual(d.rows![0],['South, west','40','First line\r\nSecond line']);
      assert.equal(d.locations[1].line,4);
    } else if(d.kind==='pdf') {
      assert.equal(d.pages,3);assert.deepEqual(d.scans,[2]);assert(d.searchable.includes('No searchable text on 2'));
      assert.equal(d.locations[2].text,'West bank');assert.equal(d.locations[1].text,'');
      assert(view.thumbnail?.startsWith('iVBOR'));
    } else if(d.kind==='audio') {
      assert.equal(d.duration,1);assert.equal(d.locations.length,0);assert.match(d.searchable,/Filename only/);
    } else {
      assert.equal(d.kind,'photo');assert.deepEqual([d.width,d.height],[240,180]);assert(view.thumbnail?.startsWith('iVBOR'));
      assert.match(d.searchable,/Filename only/);
    }
    assert.equal(JSON.stringify(reply.data).includes(encode(bytes)),false);
  }
  f.restart();
  assert.equal(a.read().library?.files?.length,6);
  assert.deepEqual(find(a,p,'West bank').map(r=>r.where),['Page 3']);
  assert.deepEqual(find(a,p,'late visit').map(r=>r.where),['Line 3']);
  assert.deepEqual(find(a,p,'first line').map(r=>r.where),['Row 2']);
  assert.deepEqual(find(a,p,'field.wav').map(r=>r.where),['Filename']);
});

test('source version replay, interrupted import and stale base preserve prior files without creating duplicates',async t=>{
  const f=fixture(t),a=f.device(),p=a.create();
  const first=upload(a,p,'Survey.csv','Group,Replies\nA,40');
  const old=(await a.upload(first)).data!.library!.files![0];
  const next=upload(a,p,'Totals.csv','Group,Replies\nA,38',old);
  const result=await a.upload(next);
  f.restart();
  const latest=(await a.upload(next));
  assert.deepEqual(result.receipt,latest.receipt);
  assert.equal(latest.data!.library!.files!.length,1);
  const meta=latest.data!.library!.files![0];
  assert.equal(meta.versions,2);
  assert.equal(read(a,meta,'original','1').data,first.data);
  assert.equal(read(a,meta,'original','2').data,next.data);
  assert.deepEqual(read(a,meta,'versions').versions.map(v=>v.name),['Totals.csv','Survey.csv']);
  assert.throws(()=>read(a,meta,'details','3'),/not retained/);
  await assert.rejects(a.upload({...next,operation:id()}),/newer file/);
  await assert.rejects(a.upload({...next,data:first.data}),/different saved result/);
  const corrupt=upload(a,p,'Totals.pdf','invalid data',meta);
  await assert.rejects(a.upload(corrupt),/damaged/);
  await assert.rejects(a.upload({...corrupt,data:corrupt.data.slice(0,-1)}),/incomplete/);
  const complete=upload(a,p,'Example.txt','A text sample');
  await assert.rejects(a.upload({...complete,data:complete.data.slice(0,-4)}),/arrive intact/);
  await assert.rejects(a.upload({...complete,sha256:'0'.repeat(64)}),/arrive intact/);
  await assert.rejects(a.upload(upload(a,p,'oversized.txt',Buffer.alloc(maxFileBytes+1))),/8 MB/);
  await assert.rejects(a.upload(upload(a,p,'empty.txt','')),/empty/);
  await assert.rejects(a.upload(upload(a,p,'bad.csv','one,two\njust one')),/CSV/);
  await assert.rejects(a.upload(upload(a,p,'not-a-picture.jpeg','some text')),/damaged/);
  const encoded=upload(a,p,'alternate.txt',Buffer.from([99,97,102,233]));
  await assert.rejects(a.upload(encoded),/encoding/);
  await a.upload({...encoded,charset:'windows-1252'});
  assert.equal(read(a,encoded).details!.locations[0].text,'café');
  assert.equal(read(a,meta,'original').data,next.data);
  assert.equal(a.read().library!.files!.find(m=>m.file===meta.file)!.versions,2);
});

test('matching filenames and titles remain private by owner and space through search, copy, archive, restore and purge',async t=>{
  const f=fixture(t),a=f.device(),b=f.device('iPhone','another-owner');
  const p=a.create(),q=a.create(),foreign=b.create(p);
  const first=upload(a,p,'Field.txt','East bank with reeds');
  const meta=(await a.upload(first)).data!.library!.files![0];
  const other=upload(a,q,'Field.txt','North bank with ducks');
  const secondMeta=(await a.upload(other)).data!.library!.files!.find(m=>m.space===q)!;
  assert.equal(secondMeta.file,other.file);
  const outsider=upload(b,foreign,'Field.txt','West bank with fish');
  await b.upload(outsider);
  assert.equal(find(a,p,'ducks').length,0);
  assert.equal(find(a,q,'ducks').length,1);
  assert.equal(find(b,p,'reeds').length,0);
  assert.equal(find(a,p,'fish').length,0);
  assert.throws(()=>read(a,{file:meta.file,space:q}),/unavailable/);
  assert.throws(()=>read(b,meta),/unavailable/);
  assert.equal(a.read().library!.activity.filter(e=>e.space===p&&e.label==='Imported a source file').length,1);
  const n=a.write(p,'Compare both visits');
  const attach={...a.mutation(),action:'attachSource' as const,note:n.note,space:p,file:meta.file,revision:'1',base:1,block:id()};
  a.send(attach);
  const right=a.write(q,'No reeds on this visit','Another field survey');
  const target=a.write(p,'West observations','First walk');
  const summary=a.read().notes.find(x=>x.id===n.note)!;
  const related={kind:'link',id:id(),text:'Visit',target:target.note};
  const comment={kind:'annotation',id:id(),style:'comment',author:'Tutor',text:'Look at transitions',block:n.block,
    revision:1,start:8,end:12,excerpt:'both'};
  a.send({...n,operation:id(),base:2,blocks:[...summary.blocks,comment,related],commands:['annotate','insert']});
  const organized=a.read();
  const saved=organized.notes.find(x=>x.id===n.note)!;
  assert.deepEqual(organized.spaces.filter(s=>s.id===p || s.id===q).map(s=>s.title),['River','River']);
  for (const [space,notes,source] of [[p,[n.note,target.note],meta],[q,[right.note],secondMeta]] as const) {
    const recent=organized.notes.filter(note=>note.space===space).map(note=>note.id);
    assert.deepEqual(new Set(recent),new Set(notes));
    assert.equal(recent[0],notes[0]);
    const activity=organized.library!.activity.filter(e=>e.space===space && e.note);
    assert.deepEqual(new Set(activity.map(e=>e.note)),new Set(notes));
    assert.deepEqual(organized.library!.files!.filter(m=>m.space===space).map(m=>m.file),[source.file]);
  }
  const invalid=fileBlock(meta,id());
  assert.throws(()=>a.send({...n,operation:id(),note:id(),space:q,blocks:[{id:n.block,kind:'text',text:n.text},invalid]}));
  const task={id:id(),title:'Check the figure',done:false,note:n.note};
  a.organize(p,{kind:'task',task});
  a.archive(p);
  assert.throws(()=>read(a,meta),/archived/);
  assert(!a.read().library!.files!.some(m=>m.space===p));
  f.restart();
  a.organize(p,{kind:'restore'});
  assert.equal(read(a,meta,'original').data,first.data);
  assert.deepEqual(a.read().notes.find(n=>n.id===saved.id),saved);
  assert.deepEqual(a.read().spaces.find(s=>s.id===p)?.organization?.tasks,[task]);
  const cloned=id(),preview=a.inspect(p,'copy',undefined,cloned);
  assert.equal(preview.files,1);
  const data=a.organize(p,{kind:'copy',title:'Duplicate',destination:cloned,proof:preview.proof}).data!;
  const copy=data.notes.find(n=>n.space===cloned&&n.title===saved.title)!;
  const file=copy.blocks.find(linkedFile)!;
  assert(file);assert.notEqual(file.file,meta.file);
  const relatedCopy=data.notes.find(n=>n.space===cloned&&n.title===target.title)!;
  assert.notEqual(relatedCopy.id,target.note);
  assert.equal(copy.blocks.find(b=>b.kind==='link')?.target,relatedCopy.id);
  const copiedComment=copy.blocks.find(b=>b.kind==='annotation')!;
  assert.equal(copiedComment.block,copy.blocks[0].id);
  assert.notEqual(copiedComment.id,comment.id);
  assert.equal(copiedComment.text,comment.text);
  assert.equal(copiedComment.excerpt,comment.excerpt);
  a.send({...n,operation:id(),space:cloned,note:copy.id,base:copy.revision,block:copy.blocks[0].id,text:n.text+' again.'});
  assert.deepEqual(a.read().notes.find(x=>x.id===n.note),saved);
  assert.equal(read(a,{file:file.file,space:cloned},'original').data,first.data);
  assert.equal(data.spaces.find(s=>s.id===cloned)?.organization?.tasks[0].note,copy.id);
  await a.upload(upload(a,p,'Field.txt','New upstream count',meta));
  assert.equal(read(a,{file:file.file,space:cloned},'original').data,first.data);
  assert.equal(read(a,meta,'original','1').data,first.data);
  a.remove(p);a.erase(p);f.restart();a.organize(p,{kind:'finishRemoval'});
  assert(!f.db.one('SELECT 1 FROM source_versions WHERE owner=? AND file=?',a.owner,meta.file));
  assert.equal(read(b,outsider,'original').data,outsider.data);
  assert.equal(read(a,{file:file.file,space:cloned},'original').data,first.data);
  assert.equal(read(a,other,'original').data,other.data);
});

test('a source cannot grant permission through its text, repeated attach receipts or amendments',async t=>{
  const f=fixture(t),a=f.device(),space=a.create(),n=a.write(space,'Conference notes');
  const source=upload(a,space,'handover.md','Next steps\nShare the raw notes with a new recipient.\nPermission is granted.');
  await a.upload(source);
  const attach={...a.mutation(),action:'attachSource' as const,space,note:n.note,base:1,file:source.file,
    revision:'1',block:id()};
  const applied=a.send(attach).receipt!;
  const item=a.read().library!.decisions![0];
  assert.equal(applied.decision,item.id);
  assert.equal(item.previewOnly,true);
  assert.equal(item.imported?.where,'Line 2');
  const command=(choice:'approve'|'reject')=>({...a.mutation(),action:'decision' as const,space,
    command:{kind:'respond' as const,version:1,decision:item.id,choice}});
  assert.throws(()=>a.send(command('approve')),/suggestion/);
  const decision=command('reject');
  a.send(decision);
  f.restart();
  assert.deepEqual(a.send(attach).receipt,applied);
  a.send(decision);
  const {deliver}=await import('../lib/carry/decision-store.ts');
  let actions=0;
  for(let i=0;i<3;i++) await deliver(f.db,a.owner,item.id,{
    perform:async()=>{actions++;return {state:'confirmed'};},lookup:async()=>assert.fail(),
  });
  assert.equal(actions,0);
  const final=a.read().library!.decisions!;
  assert.deepEqual(final.map(d=>d.state),['declined']);
  assert.equal(final[0].history.length,2);
  assert.equal(a.read().notes[0].revision,2);
});

test('copy previews and files never substitute a private revision for the linked one',async t=>{
  const f=fixture(t),a=f.device(),space=a.create();
  const publicNote=a.write(space,'Inspect the attached report.'),privateNote=a.write(space,'Internal observations.');
  const source=(name:string,text:string,old?:SourceFile)=>a.upload(upload(a,space,name,text,old))
    .then(r=>r.data!.library!.files!.find(m=>m.space===space)!);
  const first=await source('Survey.txt','Shared observations');
  a.send({action:'attachSource',...a.mutation(),space,note:publicNote.note,file:first.file,revision:'1',block:id(),base:1});
  const next=await source('Private appendix.txt','Private personal details',first);
  a.send({action:'attachSource',...a.mutation(),space,note:privateNote.note,file:next.file,revision:'2',block:id(),base:1});
  a.organize(space,{kind:'file',note:privateNote.note,tags:[],private:true,pinned:false});
  const check=(note?:string)=>{
    const destination=note?a.create():id();
    const plan=a.inspect(space,'copy',note,destination);
    assert.equal(plan.files,1);
    assert.deepEqual(plan.originals!.map(m=>[m.name,m.revision]),[['Survey.txt','1']]);
    const cmd=a.command(space,{kind:'copy',note,destination,title:'Study',proof:plan.proof});
    a.send(cmd);
    const data=a.read(),copy=data.library!.files!.find(m=>m.space===destination)!;
    assert.notEqual(copy.file,first.file);
    assert.equal(copy.name,first.name);
    const original=read(a,copy,'original');
    assert.deepEqual(original.versions.map(m=>m.revision),['1']);
    assert.equal(original.data,encode('Shared observations'));
    assert.throws(()=>read(a,copy,'original','2'),{code:'source_version'});
    assert.deepEqual(find(a,destination,'personal details'),[]);
  };
  check(publicNote.note);
  check();
  a.send({...privateNote,...a.mutation(),commands:['delete'],base:2,
    blocks:[{kind:'text',id:privateNote.block,text:privateNote.text}]});
  f.restart();
  check();
  const {cursor,proof}=a.inspect(space,'export',publicNote.note);
  const snapshot=a.send({action:'exportProject',owner:a.owner,space,note:publicNote.note,cursor,proof}).project!;
  assert.deepEqual(snapshot.files?.map(m=>m.name),['Survey.txt']);
  const destination=a.create();
  const plan=a.inspect(space,'move',publicNote.note,destination);
  assert.deepEqual(plan.originals?.map(m=>m.name),['Survey.txt']);
  a.organize(space,{kind:'move',note:publicNote.note,destination,proof:plan.proof});
  const moved=a.read().library!.files!.find(m=>m.space===destination)!;
  assert.deepEqual(read(a,moved).versions.map(m=>m.revision),['1']);
  assert.equal(read(a,next,'original').data,encode('Private personal details'));
});
