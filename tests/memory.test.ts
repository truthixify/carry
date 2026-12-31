import {accountAction} from '../lib/carry/account-store.ts';
import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id} from 'node:crypto';
import {workOSLogin} from '../lib/carry/identity.ts';
import {fixture} from './workspace-fixture.ts';
import type {DecisionCommand,Proposal} from '../lib/carry/decisions.ts';
import {memoryRequest,type MemoryRequest,type MemoryResult} from '../lib/carry/memory.ts';
import {memoryAction,removeRetiredMemory,retireMemory} from '../lib/carry/memory-store.ts';
import {gatewayDocuments,gatewayMemory,type DocumentConnector,type MemoryConnector,type MemoryIndex,type MemoryVector} from '../lib/carry/pinecone.ts';

const selector='a'.repeat(64);
function setup(t:TestContext,documents?:DocumentConnector) {
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),owner=phone.owner;
  const space=phone.create(),second=phone.create(id(),'River archive study');
  const note=phone.write(space,'Sample size was forty. Counted near the west bank.','First study');
  const login=(label:'iPad'|'iPhone',subject='invented-1')=>workOSLogin(f.db,{subject,providerSession:id(),name:'Reader'},label);
  const token=login('iPhone'),tablet=login('iPad'),outsider=login('iPhone','other-invented');
  const rule={owner,connector:selector,index:'field-index',dailyCharacters:4000,dailyRequests:40};
  const prev=process.env.CARRY_MEMORY_BINDINGS;
  const change=(patch?:Partial<typeof rule>&{documentProof?:string})=>{
    if(patch===undefined)delete process.env.CARRY_MEMORY_BINDINGS;
    else process.env.CARRY_MEMORY_BINDINGS=JSON.stringify([{...rule,...patch}]);
  };
  change({});
  t.after(()=>{if(prev===undefined)delete process.env.CARRY_MEMORY_BINDINGS;else process.env.CARRY_MEMORY_BINDINGS=prev});
  const written=new Map<string,MemoryVector>(),logs:string[]=[];
  const provider:MemoryIndex={
    async embed(_,kind){logs.push(kind);return [1,2,3]},
    async upsert(v){logs.push('upsert');written.set(v.id,v)},
    async query(_,projects,passages){
      assert(!projects.includes(space));assert(!passages.includes(note.note));
      logs.push('query');
      return [...written.keys(),id()].map(id=>({id,score:.91}));
    },
    async remove(ids){logs.push('remove');ids.forEach(i=>written.delete(i))},
    async contains(ids){logs.push('fetch');return new Set(ids.filter(i=>written.has(i)))},
  };
  const connect:MemoryConnector=async(key,index,ns)=>{
    assert.equal(key,selector);assert.equal(index,'field-index');assert(!ns.includes(owner));return provider;
  };
  const call=(command:MemoryRequest['command'],session=token)=>memoryAction(f.db,'workos',session,
    memoryRequest.parse({action:'memory',owner,command}),connect,documents);
  const list=()=>call({kind:'list'});
  const exact=(query:string,spaces=[space])=>call({kind:'exact',spaces,query});
  const mutation=async()=>({operation:id(),version:(await list()).catalog.version});
  const pin=async(result:MemoryResult)=>call({kind:'pin',...await mutation(),link:result.link,proof:result.proof,days:7});
  const index=async(fact:string)=>call({kind:'index',...await mutation(),fact,consent:true});
  const check=async()=>call({kind:'check',...await mutation(),consent:true});
  const related=async(query:string,spaces=[space])=>call({kind:'related',...await mutation(),query,spaces,consent:true});
  return {f,phone,pad,owner,space,second,note,token,tablet,outsider,provider,logs,written,change,call,list,exact,mutation,pin,index,check,related};
}
test('exact memory keeps both emoji intact across excerpt context limits',async t=>{
  const s=setup(t);
  const line='📚'+'a'.repeat(263)+' subset '+'b'.repeat(263)+'📚';
  s.phone.write(s.space,line,'Data');
  const page=await s.exact('subset');
  assert.equal(page.results?.length,1);
  const {hit,link}=page.results![0];
  const {before,match,after}=hit.excerpt;
  assert(before.isWellFormed() && match.isWellFormed() && after.isWellFormed());
  assert(before.includes('📚') && after.includes('📚'));
  assert.equal(line.slice(link.start,link.end),match);
  assert.equal(line.slice(hit.start!,hit.end!),'subset');
});
test('current dates, source surroundings, two similar projects and private supervisor comments stay distinct',async t=>{
  const s=setup(t);
  s.phone.write(s.second,'Sample size was 78.','Other study');
  s.f.device('iPhone','other-invented').create(s.space,'Private study');
  const when=Date.now()-86400_000,anchor={block:s.note.block,revision:1,start:0,end:6,quote:'Sample'};
  s.phone.send({...s.phone.mutation(),action:'collaborate',command:{kind:'question',space:s.space,note:s.note.note,anchor,
    text:'Sample size must be 38. Remove two duplicates.',publish:false,imported:{origin:'Page 4',label:'Supervisor',when}}});
  const a=await s.exact('Sample size');
  assert.equal(a.results?.length,2);assert.match(a.clarify!,/disagree/);
  const comment=a.results!.find(r=>r.hit.thread)!;
  assert.equal(comment.hit.at,when);assert.equal(comment.hit.where,'Supervisor · Page 4');
  assert.match(comment.hit.excerpt.match,/38.*duplicates/);
  assert.equal(comment.hit.start,0);assert.equal(comment.hit.end,6);
  assert(!JSON.stringify(a).includes('78.'));
  const b=await s.exact('Sample size',[s.space,s.second]);
  assert.match(b.clarify!,/Several projects/);
  assert.equal(b.results!.length,3);
  const pin=await s.pin(comment);
  assert.equal(pin.facts[0].state,'current');
  assert(!JSON.stringify(s.pad.read().library?.memory).includes('Supervisor'));
  const before=s.pad.read().cursor;
  const inspection=await s.call({kind:'inspect',fact:pin.facts[0].id},s.tablet);
  assert.equal(inspection.results?.[0]?.fact,pin.facts[0].id);
  assert.notEqual(inspection.workspaceCursor,before);
  assert.equal(inspection.workspaceCursor,s.pad.read().cursor);
  await assert.rejects(s.call({kind:'inspect',fact:pin.facts[0].id},s.outsider),{code:'unavailable'});
  const scoped=await s.call({kind:'exclude',...await s.mutation(),space:s.space,excluded:true},s.tablet);
  assert.notEqual(inspection.workspaceCursor,s.pad.read().cursor);
  assert.equal(scoped.facts[0].state,'excluded');
  assert.equal(scoped.facts[0].title,undefined);
  assert.deepEqual((await s.exact('Sample size')).results,[]);
  assert.equal((await s.exact('Sample size',[s.space,s.second])).results?.length,1);
  assert.deepEqual(s.logs,[]);
});
test('one approved write, an explicit readback, current-only semantic results and delayed deletion',async t=>{
  const s=setup(t);
  const first=(await s.exact('Sample')).results![0];
  const [fact]=(await s.pin(first)).facts;
  const command={kind:'index' as const,...await s.mutation(),fact:fact.id,consent:true as const};
  assert.equal((await s.call(command)).facts[0].index,'sent');
  s.f.restart();
  await s.call(command);
  assert.deepEqual(s.logs,['passage','upsert']);
  assert.equal((await s.check()).facts[0].index,'visible');
  const hit=await s.related('How large was the group?');
  assert.equal(hit.results?.length,1);assert.equal(hit.results![0].score,.91);
  assert.equal(hit.results![0].hit.note,s.note.note);
  assert.match(hit.results![0].hit.excerpt.match,/forty/);
  assert(hit.facts[0].lastUse);
  const metadata=JSON.stringify([...s.written.values()][0].metadata);
  for(const word of ['forty',s.owner,s.space,s.note.note])assert(!metadata.includes(word));
  s.phone.send({...s.note,base:1,text:'Corrected size 38.',operation:id()});
  const blocked=await s.related('Sample');
  assert.deepEqual(blocked.results,[]);assert.equal(blocked.catalog.removing,1);
  assert.equal(blocked.facts[0].state,'unavailable');
  assert.equal(s.logs.filter(x=>x==='upsert').length,1);
  const remove=s.provider.remove;
  s.provider.remove=async()=>{};
  assert.equal((await s.check()).catalog.removing,1);
  s.provider.remove=remove;
  assert.equal((await s.check()).catalog.removing,0);
  assert.equal(s.written.size,0);
  await assert.rejects(s.pin(first),{code:'changed'});
});
test('forget during upsert and exclusion during query cannot restore a passage',async t=>{
  const s=setup(t);
  const [f]=(await s.pin((await s.exact('forty')).results![0])).facts;
  const put=s.provider.upsert;
  s.provider.upsert=async(v,signal)=>{
    await s.call({kind:'forget',fact:f.id,...await s.mutation()},s.tablet);
    await put(v,signal);
  };
  const gone=await s.index(f.id);
  assert.equal(gone.catalog.removing,1);assert.deepEqual(gone.facts,[]);
  assert.deepEqual((await s.related('head count')).results,[]);
  assert.match(s.phone.read().notes[0].blocks[0].text as string,/forty/);
  s.provider.upsert=put;
  const [second]=(await s.pin((await s.exact('forty')).results![0])).facts;
  await s.index(second.id);
  const query=s.provider.query;
  s.provider.query=async(...args)=>{
    await s.call({kind:'exclude',space:s.space,excluded:true,...await s.mutation()},s.tablet);
    return query(...args);
  };
  const result=await s.related('forty');
  assert.deepEqual(result.results,[]);assert(!JSON.stringify(result).includes('forty'));
  assert.equal(result.catalog.removing,2);
});
test('a file replacement, retention and connection loss never restore text through a stale vector',async t=>{
  const s=setup(t),file=id();
  async function upload(body:string,previous?:string) {
    const bytes=Buffer.from(body);
    await s.phone.upload({...s.phone.mutation(),action:'importSource',space:s.space,name:'Letter.txt',file,
      previous,bytes:bytes.length,data:bytes.toString('base64')});
  }
  await upload('Discuss the willow plot.');
  const [f]=(await s.pin((await s.exact('willow')).results![0])).facts;
  await s.index(f.id);
  const hit=await s.related('Which plot?');
  assert.equal(hit.results![0].hit.source!.revision,'1');
  await upload('Discuss the maple plot.','1');
  assert.equal((await s.call({kind:'inspect',fact:f.id})).results,undefined);
  const [fresh]=(await s.pin((await s.exact('maple')).results![0])).facts;
  await s.index(fresh.id);
  s.change();
  const fallback=await s.related('maple');
  assert.equal(fallback.results?.length,1);
  assert.equal(fallback.results?.[0].score,undefined);
  assert.equal(fallback.catalog.removing,2);
  s.change({});
  const v=await s.call({kind:'keep',fact:fresh.id,days:1,...await s.mutation()});
  assert(v.facts[0].expires<=Date.now()+86_400_000);
  s.f.db.run("UPDATE memory_policy SET detail=json_set(detail,'$.facts[0].expires',0) WHERE owner=?",s.owner);
  assert.equal((await s.list()).facts.length,1);
});
test('corrected planning preferences, stale writes and budget refusal',async t=>{
  const s=setup(t),cmd={kind:'prefer' as const,space:s.space,minutes:20,...await s.mutation()};
  const updated=await s.call(cmd);
  assert.equal(updated.catalog.preferences[0].minutes,20);
  await assert.rejects(s.call({...cmd,operation:id(),minutes:25}),{code:'changed'});
  await s.call({...cmd,...await s.mutation(),minutes:25},s.tablet);
  assert.equal(s.phone.read().library?.memory?.preferences[0].minutes,25);
  await s.call({...cmd,...await s.mutation(),minutes:null});
  assert.deepEqual(s.pad.read().library?.memory?.preferences,[]);
  const [f]=(await s.pin((await s.exact('forty')).results![0])).facts;
  s.change({dailyCharacters:4});
  assert.match((await s.index(f.id)).notice!,/allowance/);
  s.change({});
  await s.call({kind:'pause',paused:true,...await s.mutation()});
  assert.match((await s.index(f.id)).notice!,/paused/);
  assert.deepEqual(s.logs,[]);
});
test('the isolated Pinecone transport encodes a dense index request with a scoped filter and no credentials',async()=>{
  const vector=Array.from({length:1024},()=>.001),ns='carry-'+'q'.repeat(43);
  let calls=0;
  const connector=gatewayMemory(async provider=>{assert.equal(provider,'pinecone');return 'https://gateway.invalid/route'},async(input,init)=>{
    const u=new URL(String(input)),body=init?.body&&JSON.parse(String(init.body));
    assert.equal(init?.redirect,'error');
    const h=new Headers(init?.headers);assert.equal(h.get('X-Pinecone-Api-Version'),'2025-10');
    assert(!h.has('Api-Key'));calls++;
    if(u.pathname==='/route/embed'){assert.equal(body.parameters.input_type,'query');return Response.json({data:[{values:vector}]})}
    if(init?.method==='GET'){
      assert.equal(u.searchParams.get('namespace'),ns);
      return Response.json({vectors:{v:{}}});
    }
    assert.equal(body.namespace,ns);
    if(u.pathname.endsWith('/query')){
      assert.deepEqual(body.filter.project,{$in:['scope']});
      assert.deepEqual(body.filter.passage,{$in:['entry']});
      assert.equal(body.includeValues,false);return Response.json({matches:[{id:'v',score:.9}]});
    }
    if(u.pathname.endsWith('/vectors/upsert'))return Response.json({upsertedCount:1});
    assert.equal(u.pathname,'/route/indexes/field-index/vectors/delete');
    assert.deepEqual(body.ids,['v']);return Response.json({});
  });
  const api=await connector(selector,'field-index',ns),signal=new AbortController().signal;
  const values=await api.embed('group size','query',signal);
  await api.upsert({id:'v',values,metadata:{owner:ns,project:'scope',source:'ref',passage:'entry',version:'1',checked:1}},signal);
  assert.equal((await api.query(values,['scope'],['entry'],signal))[0].id,'v');
  assert((await api.contains(['v'],signal)).has('v'));
  await api.remove(['v'],signal);assert.equal(calls,5);
});

test('a document index requires passage-specific consent, filtered search and a checked removal',async t=>{
  const calls:string[]=[];
  let ns='',key='',passage='',project='',deleting=false;
  const documents=gatewayDocuments(async (provider,selectorValue)=>{
    assert.equal(provider,'pinecone');
    assert.equal(selectorValue,selector);
    return 'https://gateway.invalid/approved';
  },async(input,init)=>{
    const u=new URL(String(input)),body=JSON.parse(String(init?.body));
    const h=new Headers(init?.headers);
    assert.equal(h.get('X-Pinecone-Api-Version'),'2026-10');
    assert.equal(init?.method,'POST');assert.equal(init.redirect,'error');
    assert(!h.has('Api-Key'));assert(!h.has('Authorization'));assert(!u.search);
    const endpoint=u.pathname.split('/').at(-1)!;
    calls.push(endpoint);
    if(endpoint==='upsert'){
      const [record]=body.documents;
      assert.equal(body.documents.length,1);
      assert.equal(record.chunk_text,'Sample size was forty. Counted near the west bank.');
      assert.deepEqual(Object.keys(record).sort(),['_id','checked','chunk_text','owner','passage','project','source','version']);
      ns=record.owner;key=record._id;passage=record.passage;project=record.project;
      assert.match(ns,/^carry-[A-Za-z0-9_-]{43}$/);
      assert(!JSON.stringify(record).includes(s.owner));assert(!JSON.stringify(record).includes(s.space));
    }
    assert.equal(u.pathname,'/approved/indexes/field-index/namespaces/'+ns+'/documents/'+endpoint);
    if(endpoint==='upsert')return Response.json({upserted_count:1});
    if(endpoint==='delete'){
      assert.deepEqual(body,{ids:[key]});deleting=true;
      return new Response(null,{status:202});
    }
    if(endpoint==='fetch'){
      assert.deepEqual(body,{ids:[key],include_fields:['owner']});
      return Response.json({namespace:ns,documents:deleting?{}:{[key]:{_id:key,owner:ns}}});
    }
    assert.equal(endpoint,'search');
    assert.deepEqual(body,{score_by:[{type:'embed',fields:['chunk_text'],query:'How many were observed?'}],
      filter:{owner:{$eq:ns},project:{$in:[project]},passage:{$in:[passage]}},include_fields:[],top_k:20});
    return Response.json({namespace:ns,matches:[{_id:key,_score:.84,chunk_text:'Never use the remote excerpt'},
      {_id:id(),_score:.99}]});
  });
  const s=setup(t,documents);
  const original=(await s.exact('forty')).results![0];
  const [first]=(await s.pin(original)).facts;
  s.phone.write(s.space,'A private, unrelated paragraph.','Other note');
  const [other]=(await s.pin((await s.exact('private')).results![0])).facts;
  const cmd={kind:'index' as const,fact:first.id,consent:true as const,storeTextProof:original.proof,...await s.mutation()};
  assert.match((await s.call(cmd)).notice!,/storage terms/);
  s.change({documentProof:original.proof});
  const page=await s.list();
  assert.equal(page.catalog.storesText,true);
  assert.equal(page.facts.find(x=>x.id===first.id)?.mayStoreText,true);
  assert.equal(page.facts.find(x=>x.id===other.id)?.mayStoreText,false);
  assert.match((await s.index(first.id)).notice!,/storage terms/);
  assert.match((await s.call({...cmd,storeTextProof:'B'.repeat(43)})).notice!,/storage terms/);
  assert.match((await s.call({...cmd,fact:other.id})).notice!,/outside the approved/);
  await assert.rejects(s.call(cmd,s.outsider),{code:'unavailable'});
  assert.deepEqual(calls,[]);
  assert.equal((await s.call(cmd)).facts.find(x=>x.id===first.id)?.index,'sent');
  await s.call(cmd);
  assert.equal((await s.check()).facts.find(x=>x.id===first.id)?.index,'visible');
  const q='How many were observed?';
  assert.deepEqual((await s.exact(q)).results,[]);
  const found=await s.related(q);
  assert.equal(found.results?.length,1);
  assert.equal(found.results![0].proof,original.proof);
  assert.equal(found.results![0].hit.excerpt.match,original.hit.excerpt.match);
  assert.equal(found.catalog.remainingRequests,37);
  await s.call({kind:'forget',fact:first.id,...await s.mutation()});
  assert.deepEqual((await s.related(q)).results,[]);
  assert.equal((await s.check()).catalog.removing,0);
  assert.deepEqual(calls,['upsert','fetch','search','delete','fetch']);
  assert.deepEqual(s.logs,[]);
});

test('unacknowledged writes check for an existing ID before deletion and wait for confirmed absence',async t=>{
  const s=setup(t);
  const [f]=(await s.pin((await s.exact('Sample')).results![0])).facts;
  const put=s.provider.upsert;
  s.provider.upsert=async()=>{throw Error('No namespace was created.')};
  const remove=s.provider.remove;
  s.provider.remove=async()=>{throw Error('Unknown namespace.')};
  t.mock.timers.enable({apis:['Date'],now:Date.now()});
  assert.equal((await s.index(f.id)).catalog.removing,1);
  assert.equal((await s.check()).catalog.removing,1);
  t.mock.timers.tick(120_001);
  assert.equal((await s.check()).catalog.removing,0);
  s.provider.upsert=async(...args)=>{await put(...args);throw Error('Response lost.')};
  s.provider.remove=remove;
  assert.equal((await s.index(f.id)).catalog.removing,1);
  assert.equal(s.written.size,1);
  t.mock.timers.tick(120_001);
  assert.equal((await s.check()).catalog.removing,1);
  assert.equal(s.written.size,0);
  assert.equal((await s.check()).catalog.removing,0);
  assert.deepEqual(s.logs.slice(-3),['fetch','remove','fetch']);
});

test('foreign and malformed document receipts cannot count as visibility or removal',async()=>{
  const ns='carry-'+'q'.repeat(43);
  const signal=new AbortController().signal;
  for(const body of [{namespace:'other',documents:{}},{namespace:ns},{namespace:ns,documents:{y:{_id:'y',owner:ns}}},
      {namespace:ns,documents:{x:{_id:'x',owner:'other'}}},{namespace:ns,documents:{x:{_id:'other',owner:ns}}}]){
    const api=await gatewayDocuments(async()=>'https://gateway.invalid',async()=>Response.json(body))(selector,'field-index',ns);
    await assert.rejects(api.contains(['x'],signal));
  }
});

test('account removal retains only opaque receipts and requires the matching former binding to finish',async t=>{
  const s=setup(t);
  const [f]=(await s.pin((await s.exact('forty')).results![0])).facts;
  await s.index(f.id);
  const raw=JSON.stringify(JSON.parse(process.env.CARRY_MEMORY_BINDINGS!)[0]);
  const connect:MemoryConnector=async()=>s.provider;
  await assert.rejects(removeRetiredMemory(s.f.db,raw,connect));
  retireMemory(s.f.db,s.owner);
  s.f.db.run('DELETE FROM memory_policy WHERE owner=?',s.owner);
  const rows=JSON.stringify(s.f.db.all('SELECT * FROM memory_vectors'));
  for(const value of [s.owner,s.space,'forty',s.note.note,selector,f.id])assert(!rows.includes(value));
  assert.equal((await removeRetiredMemory(s.f.db,raw.replace('field-index','other-index'),connect)).attempted,0);
  assert.deepEqual(await removeRetiredMemory(s.f.db,raw,connect),{attempted:1,remaining:0});
  assert.equal(s.written.size,0);
});

test('simultaneous tablet and phone requests compete for one remaining search without consuming it twice',async t=>{
  const s=setup(t);
  const previous=process.env.CARRY_CONNECTED_REQUESTS_PER_DAY;
  t.after(()=>{if(previous===undefined)delete process.env.CARRY_CONNECTED_REQUESTS_PER_DAY;else process.env.CARRY_CONNECTED_REQUESTS_PER_DAY=previous});
  process.env.CARRY_CONNECTED_REQUESTS_PER_DAY='5';
  const [fact]=(await s.pin((await s.exact('Sample')).results![0])).facts;
  await s.index(fact.id);
  await s.check();
  const report=(token:string)=>accountAction(s.f.db,'workos',token,{kind:'read'}).reply.accountInfo!.limits!.daily.find(row=>row.kind==='combined')!;
  assert.equal(report(s.tablet).used,3);
  const first={kind:'related' as const,query:'Sample',spaces:[s.space],consent:true as const,...await s.mutation()};
  const other={...first,operation:id()};
  const results=await Promise.all([s.call(first),s.call(other,s.tablet)]);
  assert.equal(results.filter(r=>r.notice?.includes('daily allowance')).length,1);
  assert.equal(s.logs.filter(v=>v==='query').length,2);
  assert.deepEqual(report(s.tablet),report(s.token));
  assert.equal(report(s.token).state,'full');
  assert.equal(report(s.token).used,5);
  const counts=s.logs.length;
  s.f.restart();
  const firstBlocked=results[0].notice?.includes('daily allowance')===true;
  const winning=firstBlocked?other:first,blocked=firstBlocked?first:other;
  const replay=await s.call(winning,firstBlocked?s.tablet:s.token);
  assert.match(replay.notice!,/already ran/);
  // The accepted query updated the source's last use. The rejected
  // command has no receipt and cannot revive its superseded policy.
  await assert.rejects(s.call(blocked,firstBlocked?s.token:s.tablet),{code:'changed'});
  assert.match((await s.related('Sample')).notice!,/daily allowance/);
  assert.equal(s.logs.length,counts);
  assert.equal(report(s.token).used,5);
  assert.equal((await s.exact('Sample')).results?.length,1);
});

test('a pause after embedding prevents the next external write or query and retains exact lookup',async t=>{
  const before=process.env.CARRY_PAUSED_FEATURES;
  t.after(()=>{if(before===undefined)delete process.env.CARRY_PAUSED_FEATURES;else process.env.CARRY_PAUSED_FEATURES=before});
  delete process.env.CARRY_PAUSED_FEATURES;
  const s=setup(t);
  const [first]=(await s.pin((await s.exact('Sample')).results![0])).facts;
  const embed=s.provider.embed;
  const pause:typeof embed=async(...args)=>{
    const v=await embed(...args);
    process.env.CARRY_PAUSED_FEATURES='memory';
    return v;
  };
  s.provider.embed=pause;
  const result=await s.index(first.id);
  assert.match(result.notice!,/could not be confirmed/);
  assert.deepEqual(s.logs,['passage']);
  assert.equal(s.written.size,0);
  assert.equal((await s.exact('Sample')).results?.length,1);
  delete process.env.CARRY_PAUSED_FEATURES;
  const other=setup(t);
  const [second]=(await other.pin((await other.exact('Sample')).results![0])).facts;
  await other.index(second.id);
  const query=other.provider.embed;
  other.provider.embed=async(...args)=>{
    const v=await query(...args);
    process.env.CARRY_PAUSED_FEATURES='memory';
    return v;
  };
  const fallback=await other.related('Sample');
  assert.deepEqual(other.logs,['passage','upsert','query']);
  assert.equal(fallback.results?.length,1);
  assert.match(fallback.notice!,/Exact lookup/);
  assert.match((await other.related('Sample')).notice!,/Related search is paused/);
  assert.equal(other.logs.length,3);
});

test('an answer cites only the selected current passage after approval and keeps the previous note recoverable',async t=>{
  const s=setup(t),{phone,pad,space,note}=s,file=id();
  async function upload(text:string,previous?:string) {
    const bytes=Buffer.from(text);
    await phone.upload({...phone.mutation(),action:'importSource',space,name:'Field.txt',file,
      previous,bytes:bytes.length,data:bytes.toString('base64')});
  }
  await upload('Rain carries suspended silt.\nMeasure both samples.');
  const [fact]=(await s.pin((await s.exact('silt')).results![0])).facts;
  const hit=(await s.exact('silt')).results![0];
  assert.equal(hit.fact,fact.id);
  // Exact search highlights only the query. The proof covers the
  // displayed passage, including its authorized surrounding words.
  const support={source:{...hit.hit.source!,start:hit.link.start,end:hit.link.end},proof:hit.proof,fact:fact.id};
  const source={note:note.note,revision:1},block=note.block;
  const response='Particles 🪨 make the river cloudy.';
  const prepare=(ref=support,prior=note.text)=>{
    const proposal:Proposal={source,summary:'Check answer',effect:{kind:'edit',block,target:source,text:prior+' '+response},
      answer:{item:id(),format:'explanation',prompt:'Why?',block,response,seconds:10,sources:[],support:ref}};
    return phone.send({...phone.mutation(),space,action:'decision',command:{kind:'prepare',proposal}}).receipt!.decision!;
  };
  const read=()=>pad.read().notes.find(x=>x.id===note.note)!;
  const decision=(key:string)=>pad.read().library!.decisions!.find(v=>v.id===key)!;
  const respond=(command:DecisionCommand)=>pad.send({...pad.mutation(),space,action:'decision',command});
  const choose=(key:string,choice:'approve'|'apply'|'undo')=>respond({kind:'respond',choice,decision:key,version:decision(key).version});
  assert.throws(()=>prepare(support,'Different paragraph'),{code:'changed'});
  for(const broken of [{...support,source:{...support.source,file:id()}},{...support,proof:'a'.repeat(43)},{...support,fact:id()}]) {
    assert.equal(decision(prepare(broken)).state,'changed');
  }
  const target=prepare(),duplicate=prepare();
  assert.equal(decision(target).state,'open',decision(target).outcome);
  assert(!JSON.stringify(decision(target)).includes('suspended silt'));
  choose(target,'approve');
  assert.equal(read().revision,1);
  const apply={kind:'respond' as const,decision:target,version:decision(target).version,choice:'apply' as const};
  const call={action:'decision' as const,...pad.mutation(),space,command:apply};
  const first=pad.send(call).receipt;
  s.f.restart();
  assert.deepEqual(pad.send(call).receipt,first);
  const changed=read();
  assert.equal(changed.revision,2);
  assert.equal(changed.blocks[0].text,note.text+' '+response);
  const [annotation]=changed.blocks.filter(v=>v.kind==='annotation');
  assert.equal(annotation.style,'citation');
  assert.equal(annotation.excerpt,response);
  assert.equal(annotation.start,note.text.length+1);
  assert.equal(annotation.end,note.text.length+1+response.length);
  assert.equal(annotation.revision,2);
  assert.equal(annotation.block,block);
  assert.equal(annotation.detached,undefined);
  const [claim]=phone.read().library!.claims!;
  assert.equal(claim.source.file,file);
  assert.equal(claim.state,'valid');
  assert.equal(claim.source.revision,'1');
  assert.equal(decision(duplicate).state,'changed');
  choose(target,'undo');
  assert.equal(read().revision,3);
  assert.equal(read().blocks.length,1);
  assert.equal(read().blocks[0].text,note.text);
  assert.equal(phone.read().library?.claims?.length??0,0);
  assert.deepEqual(s.logs,[]);
});

test('an answer citation cannot cross projects or outlive consent or a source revision during review',async t=>{
  const s=setup(t),{phone,pad,space,second,note}=s,file=id();
  const upload=async(body:string,previous?:string)=>{
    const bytes=Buffer.from(body);
    await phone.upload({...phone.mutation(),action:'importSource',space,name:'Study.txt',file,
      previous,bytes:bytes.length,data:bytes.toString('base64')});
  };
  await upload('Compare silt levels.');
  const response='Check the sample after rain.';
  const another=phone.write(second,'Another class.');
  const submit=(value:MemoryResult,target=note)=>{
    const source={note:target.note,revision:1};
    const support={source:{...value.hit.source!,start:value.link.start,end:value.link.end},proof:value.proof,fact:value.fact};
    const proposal:Proposal={source,summary:'Cited answer',effect:{kind:'edit',block:target.block,target:source,text:target.text+' '+response},
      answer:{item:id(),format:'explanation',prompt:'What next?',block:target.block,response,seconds:10,sources:[],support}};
    return phone.send({...phone.mutation(),space:target.space,action:'decision',command:{kind:'prepare',proposal}}).receipt!.decision!;
  };
  const decision=(key:string)=>pad.read().library!.decisions!.find(v=>v.id===key)!;
  const first=(await s.exact('silt')).results![0];
  assert.equal(decision(submit(first,another)).state,'changed');
  const [fact]=(await s.pin(first)).facts;
  const saved=submit((await s.exact('silt')).results![0]);
  assert.equal(decision(saved).state,'open');
  await s.call({kind:'forget',...await s.mutation(),fact:fact.id});
  assert.equal(decision(saved).state,'changed');
  const fresh=submit((await s.exact('silt')).results![0]);
  pad.send({...pad.mutation(),action:'decision',space,command:{kind:'respond',choice:'approve',decision:fresh,version:decision(fresh).version}});
  assert.equal(decision(fresh).state,'approved');
  await upload('Compare temperature.','1');
  const old=decision(fresh);
  assert.equal(old.state,'changed');
  assert.throws(()=>pad.send({...pad.mutation(),action:'decision',space,command:{kind:'respond',choice:'apply',decision:fresh,version:old.version}}));
  assert(pad.read().notes.every(n=>n.revision===1));
  assert.equal(pad.read().library?.claims?.length??0,0);
  assert.deepEqual(s.logs,[]);
});
