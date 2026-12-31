import { test, type TestContext } from 'node:test';
import { strict as assert } from 'node:assert';
import { randomUUID as id } from 'node:crypto';
import { download,prepare } from './interchange.ts';
import { fixture } from './workspace-fixture.ts';
import type { BoxSample } from '../lib/carry/box.ts';
import { boxOptions, examples, sampleBox, spriteBox, type BoxProvider } from '../lib/carry/box-adapter.ts';
import { maxFileBytes } from '../lib/carry/sources.ts';

async function room(t:TestContext) {
  const f=fixture(t),a=f.device(),phone=f.device('iPhone');
  const space=a.create();
  const note=a.write(space,'We counted 40 responses.','First visit');
  const open={kind:'connect' as const,account:'field' as const,purpose:'Check the response count',exportCopies:true};
  const operation=id();
  const initial=await a.box(space,open,undefined,operation);
  assert.deepEqual((await a.box(space,open,undefined,operation)).receipt,initial.receipt);
  const file=initial.receipt!.file!,connection=initial.receipt!.connection!;
  const link=()=>a.read().library!.box?.find(b=>b.id===connection);
  const simulate=(scenario:BoxSample)=>a.box(space,{kind:'simulate',scenario,connection});
  const refresh=(adapter?:BoxProvider)=>a.box(space,{kind:'refresh',connection},adapter);
  const remove=()=>a.box(space,{kind:'disconnect',connection});
  const read=(revision?:string)=>a.send({action:'readSource',owner:a.owner,space,file,revision,include:'details'}).sourceFile!;
  const preview=async()=> (await a.box(space,{kind:'preview',connection,note:note.note,base:1,name:'Report'})).receipt!.decision!;
  const state=(decision:string)=>phone.read().library!.decisions!.find(x=>x.id===decision)!;
  const respond=(decision:string,choice:'approve'|'reject'|'withdraw')=>phone.send({
    action:'decision',...phone.mutation(),space,command:{kind:'respond',decision,choice,version:1},
  });
  const transfer=(decision:string,adapter?:BoxProvider)=>a.transfer(space,decision,adapter);
  const copies=()=>f.db.all<{id:string;name:string;original:Uint8Array}>(
    'SELECT id,name,original FROM box_sample_items WHERE owner=? AND connection=?',a.owner,connection);
  return {f,a,phone,space,note,file,connection,link,simulate,refresh,remove,read,preview,state,respond,transfer,copies,open};
}

test('sample refresh distinguishes rename, moved file, unavailable version and 40 to 38 without rewriting the original',async t=>{
  const s=await room(t);
  assert.equal(s.link()!.grant,'root_readwrite');
  assert.equal(s.read().details!.rows![0][1],'40');
  assert.equal(s.read().meta.revision,'101');
  await s.simulate('renamed');await s.refresh();
  assert.equal(s.link()!.status,'renamed');
  assert.equal(s.link()!.name,'Field counts.csv');
  assert.equal(s.read().versions.length,1);
  assert.equal(s.read().meta.name,'Responses.csv');
  await s.simulate('revised');await s.refresh();
  assert.equal(s.read().details!.rows![1][2],'38');
  assert.equal(s.read('101').details!.rows![0][1],'40');
  assert.throws(()=>s.read('100'),/not retained/);
  await s.simulate('moved');await s.refresh();
  assert.equal(s.link()!.status,'moved');
  await s.refresh();
  assert.equal(s.read().versions.length,2);
  assert.match(s.link()!.statusText,/unchanged/);
  await s.simulate('removed');await s.refresh();
  assert.equal(s.link()!.status,'removed');
  assert.throws(()=>s.read('101'),/no longer/);
  await s.simulate('expired');await s.refresh();
  assert.equal(s.link()!.status,'expired');
  await s.simulate('revised');await s.refresh();
  assert.equal(s.read('101').details!.rows![0][1],'40');
});

test('a restored Box version is the current choice on both devices and old references keep their bytes',async t=>{
  const s=await room(t);
  await s.simulate('revised');await s.refresh();
  const revised=s.read('102');
  assert.deepEqual(revised.versions.map(v=>v.revision),['102','101']);
  await s.simulate('original');await s.refresh();
  const old=s.phone.send({action:'readSource',owner:s.phone.owner,space:s.space,file:s.file,revision:'102',include:'details'}).sourceFile!;
  assert.deepEqual(old.versions.map(v=>v.revision),['101','102']);
  assert.deepEqual(old.meta,revised.meta);
  assert.equal(old.details!.rows![1][2],'38');
  assert.equal(s.read().details!.rows![0][1],'40');
  assert.equal(s.read().meta.digest,old.versions[0].digest);
  assert.throws(()=>s.read('99'),{code:'source_version'});
  await s.remove();
  assert.throws(()=>s.read('102'),{code:'file_access'});
});

test('hosted Box choices require a real owner binding and never substitute an example',async t=>{
  const owner=id(),binding={owner,account:'12',file:'34',connector:'a'.repeat(64)};
  const env={CARRY_ORIGIN:'https://carry.invalid',CARRY_BOX_BINDINGS:JSON.stringify([binding])};
  assert.deepEqual(boxOptions(id(),env),[]);
  assert.deepEqual(boxOptions(owner,env).map(o=>[o.sample,o.item]),[[false,'34']]);
  for(const CARRY_APP_ENV of ['release','integration']) assert.deepEqual(boxOptions(owner,{CARRY_APP_ENV}),[]);
  assert.deepEqual(boxOptions(owner,{CARRY_IDENTITY:'development',CARRY_APP_ENV:'test'}),examples);
  const f=fixture(t),a=f.device(),space=a.create();
  const prior=process.env.CARRY_ORIGIN;
  process.env.CARRY_ORIGIN=env.CARRY_ORIGIN;
  try {
    assert.deepEqual(a.read().library!.boxOptions,[]);
    await assert.rejects(a.box(space,{kind:'connect',account:'field',exportCopies:false,purpose:'Count'}),
      {status:404});
    assert.equal(a.read().library!.box?.length??0,0);
  } finally {
    if(prior===undefined)delete process.env.CARRY_ORIGIN;else process.env.CARRY_ORIGIN=prior;
  }
});

test('two simulated accounts with matching filenames cannot mix grants, search results, projects or owners',async t=>{
  const s=await room(t);
  const lab=await s.a.box(s.space,{...s.open,account:'lab',exportCopies:false});
  const [other,field]=lab.data!.library!.box!;
  assert.equal(field.name,other.name);
  assert.equal(other.folder,undefined);
  await assert.rejects(s.a.box(s.space,{kind:'preview',connection:other.id,note:s.note.note,base:1,name:'copy'}));
  const search=(query:string)=>s.a.send({action:'findSources',owner:s.a.owner,space:s.space,query}).matches!;
  assert.deepEqual(search('40').map(x=>x.file),[field.file]);
  assert.deepEqual(search('72').map(x=>x.file),[other.file]);
  const owner2=s.f.device('iPhone','student-b');
  owner2.create(s.space);
  await assert.rejects(owner2.box(s.space,{kind:'refresh',connection:field.id}));
  await assert.rejects(s.a.box(s.a.create(),{kind:'refresh',connection:field.id}));
  await s.remove();
  assert.throws(()=>s.read());
  assert.equal(search('40').length,0);
  assert.deepEqual(search('72').map(x=>x.file),[other.file]);
  await assert.rejects(s.refresh());
  const active=await s.a.box(s.space,{kind:'refresh',connection:other.id});
  assert.equal(active.data!.library!.box!.length,1);
  assert.equal(active.data!.library!.files!.length,1);
  assert.equal(active.data!.library!.files![0].file,other.file);
});

test('bounded and interrupted sample transfers preserve the retained source and offer a safe retry',async t=>{
  const s=await room(t);
  await s.simulate('revised');
  const oversized:BoxProvider=async(...args)=>{
    const demo=await sampleBox(...args);
    return {...demo,inspect:async()=>({...await demo.inspect(),size:maxFileBytes+1}),download:async()=>assert.fail()};
  };
  await assert.rejects(s.refresh(oversized),/exceeds 8 MB/);
  const broken:BoxProvider=async(...args)=>({...await sampleBox(...args),download:async()=>Buffer.from('short')});
  await assert.rejects(s.refresh(broken),/incomplete/);
  assert.equal(s.read().meta.revision,'101');
  await s.refresh();
  assert.equal(s.read().meta.revision,'102');
  await s.simulate('revoked');await s.refresh();
  assert.equal(s.link()!.status,'revoked');
  assert.throws(()=>s.read('102'));
  await assert.rejects(s.refresh(),/Remove this connection/);
  assert.equal(s.copies().length,0);
});

test('cancellation and a disconnected grant before or during sample dispatch make zero writes',async t=>{
  const s=await room(t);
  for (const choice of ['reject','withdraw'] as const) {
    const decision=await s.preview();
    if(choice==='withdraw') s.respond(decision,'approve');
    s.respond(decision,choice);
    await s.transfer(decision);
  }
  const waiting=await s.preview(),race=await s.preview();
  s.respond(waiting,'approve');s.respond(race,'approve');
  const revoke:BoxProvider=async(...args)=>{
    const demo=await sampleBox(...args);
    return {...demo,lookup:async()=>{await s.remove();return undefined;}};
  };
  await s.transfer(race,revoke);
  assert.equal(s.state(waiting).state,'changed');
  assert.equal(s.state(race).state,'failed');
  await assert.rejects(s.transfer(waiting));
  assert.equal(s.copies().length,0);
});

test('a remote change before upload stops approval even without a local refresh',async t=>{
  const s=await room(t);
  const decision=await s.preview();
  s.respond(decision,'approve');
  await s.simulate('revised');
  await s.transfer(decision);
  assert.equal(s.state(decision).state,'failed');
  assert.equal(s.copies().length,0);
  await s.refresh();
  const next=await s.preview();
  s.respond(next,'approve');
  s.phone.send({...s.note,base:1,text:'Recounted.',operation:id()});
  await s.transfer(next);
  assert.equal(s.state(next).state,'changed');
  assert.equal(s.copies().length,0);
});

test('an interrupted acknowledgement is reconciled by reading back the separate sample copy after restart',async t=>{
  const s=await room(t),original=s.read();
  const decision=await s.preview();
  await s.transfer(decision);
  assert.equal(s.copies().length,0);
  const item=s.state(decision);
  assert(item.box?.sample);
  assert.equal(item.box.revision,'101');
  assert(item.proposal.effect.kind==='outside');
  const bytes=Buffer.from(item.proposal.effect.message);
  s.respond(decision,'approve');
  const interrupted:BoxProvider=async(...args)=>{
    const demo=await sampleBox(...args);
    return {...demo,create:async(...params)=>{await demo.create(...params);throw new Error('Response interrupted.');}};
  };
  await s.transfer(decision,interrupted);
  assert.equal(s.state(decision).state,'unknown');
  assert.equal(s.copies().length,1);
  s.f.restart();
  await Promise.all([s.transfer(decision),s.transfer(decision)]);
  await s.transfer(decision);
  const result=s.state(decision);
  assert.equal(result.state,'completed');
  assert.equal(s.copies().length,1);
  assert.equal(result.box!.item,s.copies()[0].id);
  assert.equal(result.box!.name,s.copies()[0].name);
  assert.deepEqual(Buffer.from(s.copies()[0].original),bytes);
  assert.deepEqual(s.read(),original);
  assert.equal(result.history.filter(h=>h.state==='completed').length,1);
});

test('Sprite transport fixture uses a versioned download and creates only a separate file in the chosen folder',async()=>{
  const link={...examples[0],id:id(),file:id(),space:id(),account:'sprite' as const,sample:false,purpose:'Review',
    status:'active' as const,statusText:'',checkedAt:2};
  const bytes=Buffer.from('abc');
  let writes=0;
  const adapter=spriteBox('https://gateway.invalid/2.0',link,'77','/api/2.0/files/content',async(input,init)=>{
    const url=new URL(String(input));
    assert.equal(url.origin,'https://gateway.invalid');
    assert.equal(init?.redirect,'manual');
    if(url.pathname==='/2.0/users/me') return Response.json({id:'77'});
    if(url.pathname==='/2.0/files/41001') return Response.json({
      id:'41001',name:'Field.txt',size:3,file_version:{id:'101'},parent:{id:'8000'},
    });
    if(url.pathname==='/2.0/files/41001/content') {
      assert.equal(url.searchParams.get('version'),'101');
      return new Response(bytes);
    }
    if(url.pathname==='/2.0/folders/71001/items') return Response.json({entries:[]});
    assert.equal(url.pathname,'/api/2.0/files/content');
    assert.equal(init?.method,'POST');
    assert(init.body instanceof FormData);
    const form=init.body;
    assert.deepEqual([...form.keys()],['attributes','file']);
    assert.deepEqual(JSON.parse(String(form.get('attributes'))),{name:'New file.txt',parent:{id:'71001'}});
    assert.equal(await (form.get('file') as File).text(),'abc');
    writes++;
    return Response.json({entries:[{id:'99'}]});
  });
  const meta=await adapter.inspect();
  assert.deepEqual(await adapter.download(meta),bytes);
  assert.equal(await adapter.lookup('New file.txt'),undefined);
  await assert.rejects(adapter.create('New file.txt',bytes,()=>false));
  assert.equal(await adapter.create('New file.txt',bytes,()=>true),'99');
  assert.equal(writes,1);
});

test('revoking a connection locks its reference without preventing a nearby paragraph edit',async t=>{
  const s=await room(t);
  s.a.send({action:'attachSource',...s.a.mutation(),space:s.space,file:s.file,revision:'101',
    note:s.note.note,base:1,block:id()});
  const attached=s.a.read().notes[0].blocks[1];
  await s.remove();
  const text='A nearby paragraph changed.';
  const value={...s.note,operation:id(),base:2,text};
  s.a.send(value);
  assert.deepEqual(s.a.read().notes[0].blocks[1],attached);
  assert.throws(()=>s.a.send({...value,operation:id(),note:id(),base:0,blocks:[{kind:'text',id:s.note.block,text},attached]}),/access/i);
  assert.throws(()=>s.a.send({...value,operation:id(),base:3,blocks:[{kind:'text',id:s.note.block,text},{...attached,name:'Fake.txt'}]}),/access/i);
  assert.throws(()=>s.read('101'));
});

test('PDF and ZIP need distinct approvals and deliver the exact reviewed bytes into a sample folder',async t=>{
  const s=await room(t);
  const original=s.read();
  for(const format of ['pdf','editable'] as const) {
    const item=await prepare(s.a,s.space,{format,note:s.note.note});
    const expected=await download(s.phone,item);
    const req={kind:'previewFile' as const,connection:s.connection,proof:item.proof!,transfer:item.id};
    const before=s.copies().length;
    await assert.rejects(s.a.box(s.space,{...req,proof:'0'.repeat(64)}));
    const operation=id();
    const decision=(await s.a.box(s.space,req,undefined,operation)).receipt!.decision!;
    assert.equal((await s.a.box(s.space,req,undefined,operation)).receipt!.decision,decision);
    const d=s.state(decision);
    assert.equal(d.state,'open');
    assert.equal(d.box!.portable?.digest,item.digest);
    assert(d.box!.sample);
    assert.match(d.box!.name,format==='pdf'?/\.pdf$/:/\.zip$/);
    await s.transfer(decision);
    assert.equal(s.copies().length,before);
    s.respond(decision,'approve');
    const interrupted:BoxProvider=async(...args)=>{
      const provider=await sampleBox(...args);
      return {...provider,create:async(...params)=>{await provider.create(...params);throw Error('Interrupted response');}};
    };
    await s.transfer(decision,interrupted);
    assert.equal(s.state(decision).state,'unknown');
    await s.a.portable({kind:'discard',transfer:item.id});
    s.f.restart();
    await Promise.all([s.transfer(decision),s.transfer(decision)]);
    await s.transfer(decision);
    assert.equal(s.copies().length,before+1);
    const copy=s.copies().find(v=>v.name===d.box!.name)!;
    assert.deepEqual(Buffer.from(copy.original),expected);
    assert.equal(s.state(decision).state,'completed');
    assert.equal(s.state(decision).box!.item,copy.id);
    assert.deepEqual(s.read(),original);
  }
});

test('a removed file, a changed project and a withdrawn approval each stop a staged package before delivery',async t=>{
  const s=await room(t);
  for(const stop of ['discard','change','withdraw']) {
    const item=await prepare(s.a,s.space);
    const decision=(await s.a.box(s.space,{kind:'previewFile',connection:s.connection,proof:item.proof!,transfer:item.id})).receipt!.decision!;
    s.respond(decision,'approve');
    if(stop==='change') s.a.write(s.space,'Added after preparing this copy.');
    if(stop==='discard') await s.a.portable({kind:'discard',transfer:item.id});
    if(stop==='withdraw') s.respond(decision,'withdraw');
    await s.transfer(decision);
    assert.equal(s.copies().length,0);
    assert.equal(s.state(decision).state,stop==='withdraw'?'withdrawn':'changed');
  }
});



test('a second signed-in device verifies the exact delivered copy and original without uploading twice or returning contents',async t=>{
  const s=await room(t),d=await s.preview();
  const pad=s.f.device('iPad'),outsider=s.f.device('iPhone','other-user');
  const check=(adapter?:BoxProvider)=>pad.verifyCopy(s.space,d,adapter);
  const noRead:BoxProvider=async()=>assert.fail('No Box requests are expected.');
  await assert.rejects(check(noRead),{status:404});
  s.respond(d,'approve');
  await assert.rejects(check(noRead),{status:404});
  await s.transfer(d);
  const completed=s.state(d),item=completed.box!;
  assert.equal(pad.read().library?.boxVerification,true);
  await assert.rejects(outsider.verifyCopy(s.space,d,noRead),{status:404});
  await assert.rejects(pad.verifyCopy(pad.create(),d,noRead),{status:404});
  await assert.rejects(s.a.verifyCopy(s.space,d,noRead),{status:404});
  const counts={inspections:0,originals:0,lookups:0};
  const adapter:BoxProvider=async(...args)=>{
    const demo=await sampleBox(...args);
    return {...demo,inspect:async()=>{counts.inspections++;return demo.inspect()},
      download:async remote=>{counts.originals++;return demo.download(remote)},
      lookup:async(...params)=>{counts.lookups++;return demo.lookup(...params)},create:async()=>assert.fail('Read only')};
  };
  s.f.restart();
  const result=await check(adapter);
  assert.deepEqual(result,{decision:d,space:s.space,item:item.item,revision:item.resultRevision,sample:true,
    checkedAt:result.checkedAt,original:'same',copy:'same'});
  assert(Number.isSafeInteger(result.checkedAt));
  assert.equal(s.copies().length,1);
  assert.equal(JSON.stringify(result).includes('responses'),false);
  await s.simulate('revised');
  const latest=await check(adapter);
  assert.equal(latest.original,'changed');
  assert.equal(latest.copy,'same');
  assert.deepEqual(counts,{inspections:2,originals:1,lookups:2});
  assert.deepEqual(s.state(d),completed);
  assert.equal(s.copies().length,1);
});

test('verification detects missing, replaced or edited copies and a revoked connection without retrying delivery',async t=>{
  const s=await room(t),d=await s.preview();
  s.respond(d,'approve');
  await s.transfer(d);
  const verify=(provider?:BoxProvider)=>s.phone.verifyCopy(s.space,d,provider);
  let downloaded=0;
  const replaced:BoxProvider=async(...args)=>{
    const demo=await sampleBox(...args);
    return {...demo,async lookup(name,beforeRead){
      assert(beforeRead);
      beforeRead({name,item:id(),revision:'1',parent:s.link()!.folder!,size:s.copies()[0].original.length});
      downloaded++;
      return demo.lookup(name);
    }};
  };
  assert.equal((await verify(replaced)).copy,'changed');
  assert.equal(downloaded,0);
  const original=s.copies()[0];
  const bytes=Buffer.from(original.original);bytes[0]^=1;
  s.f.db.run('UPDATE box_sample_items SET original=? WHERE owner=? AND connection=? AND id=?',
    bytes,s.a.owner,s.connection,original.id);
  assert.equal((await verify()).copy,'changed');
  s.f.db.run('DELETE FROM box_sample_items WHERE owner=? AND connection=? AND id=?',s.a.owner,s.connection,original.id);
  assert.equal((await verify()).copy,'missing');
  await s.transfer(d);
  assert.equal(s.copies().length,0);
  assert.equal(s.state(d).state,'completed');
  await s.remove();
  await assert.rejects(verify(async()=>assert.fail()),{status:404});
});

test('copy recheck respects a disconnect before the original read and after the destination read',async t=>{
  for(const when of ['source','destination']) {
    const s=await room(t),d=await s.preview();
    s.respond(d,'approve');
    await s.transfer(d);
    let reads=0;
    const provider:BoxProvider=async(...args)=>{
      const demo=await sampleBox(...args);
      return {...demo,async inspect(){const item=await demo.inspect();if(when==='source')await s.remove();return item;},
        async download(item){reads++;return demo.download(item)},
        async lookup(...params){const result=await demo.lookup(...params);await s.remove();return result;}};
    };
    await assert.rejects(s.phone.verifyCopy(s.space,d,provider),{status:404});
    assert.equal(reads,when==='source'?0:1);
    assert.equal(s.copies().length,1);
  }
});
