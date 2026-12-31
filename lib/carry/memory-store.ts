import {remoteAllowed,requestBlock} from './resource-limits.ts';
import {randomUUID} from 'node:crypto';
import {z} from 'zod';
import type {Database} from './database.ts';
import {authorize,digest,type Identity,type Session} from './identity.ts';
import {canonical} from './document.ts';
import {CarryError,missing,stale} from './problem.ts';
import {reconcileBoxAccess} from './box-store.ts';
import {gatewayDocuments,gatewayMemory,type DocumentConnector,type DocumentIndex,type IndexReceipts,
  type MemoryConnector,type MemoryIndex} from './pinecone.ts';
import {allowedSpace,authorizedFact,exactMemory,rankResults,resolveLink,readMemoryPolicy as policy} from './memory-source.ts';
import type {LengthChoice,MemoryCatalog,MemoryFact,MemoryMark,MemoryPage,MemoryPolicy,MemoryRequest,MemoryResult} from './memory.ts';

const binding=z.strictObject({
  owner:z.uuid(),connector:z.string().regex(/^[0-9a-f]{64}$/),index:z.string().regex(/^[a-z0-9][a-z0-9-]{0,43}[a-z0-9]$/),
  dailyCharacters:z.int().min(0).max(1_000_000),dailyRequests:z.int().min(0).max(5000),
  // A document index retains text. Only the explicitly approved version
  // of one passage can be sent, even if another client asks for more.
  documentProof:z.string().regex(/^[A-Za-z0-9_-]{43}$/).optional(),
});
type Binding=z.infer<typeof binding>;
type Index=MemoryIndex|DocumentIndex;
type Command=MemoryRequest['command'];
type Mutation=Extract<Command,{operation:string}>;
type ProviderCommand=Extract<Command,{kind:'index'|'related'|'check'}>;
type VectorRow={
  namespace:string;id:string;passage:string;binding:string;state:Exclude<MemoryMark['index'],'off'>;
  at:number;updated:number;safe:number;
};
const day=86_400_000;
const namespace=(owner:string)=>'carry-'+digest('memory/owner/'+owner);
const projectKey=(owner:string,space:string)=>digest('memory/project/'+owner+'/'+space);
const address=(rule:Binding)=>digest(rule.connector+'/'+rule.index);
const sameRule=(a:Binding,b:Binding)=>address(a)===address(b)&&a.documentProof===b.documentProof;
const eligiblePassage=(rule:Binding,f:MemoryFact)=>!rule.documentProof||rule.documentProof===f.proof;
function openIndex(rule:Binding,connect:MemoryConnector,documents:DocumentConnector):Promise<Index> {
  const open=rule.documentProof?documents:connect;
  return open(rule.connector,rule.index,namespace(rule.owner));
}
const entry=(fact:MemoryFact)=>digest('memory/passages/'+fact.id+'/'+fact.proof);
const offline='The related index is unavailable. Exact lookup is still available.';
const paused='Learning is paused. Exact lookup still uses your current sources.';
const full='The connected search allowance has been reached. Exact lookup is still available.';
export function memoryBinding(client:Session,raw=process.env.CARRY_MEMORY_BINDINGS) {
  if(client.identity!=='workos'||!raw||Buffer.byteLength(raw)>98_304)return;
  try {
    const choices=z.array(binding).max(500).parse(JSON.parse(raw)).filter(v=>v.owner===client.owner);
    if(choices.length===1)return choices[0];
  }catch{}
}
function budget(db:Database,rule:Binding,now:number) {
  const row=db.one<{c:number;r:number}>(`SELECT coalesce(sum(characters),0) c,coalesce(sum(requests),0) r
    FROM memory_commands WHERE owner=? AND at>=? AND at<?`,rule.owner,Math.floor(now/day)*day,(Math.floor(now/day)+1)*day)!;
  return {remainingCharacters:Math.max(0,rule.dailyCharacters-row.c),remainingRequests:Math.max(0,rule.dailyRequests-row.r)};
}
function save(db:Database,owner:string,p:MemoryPolicy) {
  p.version++;
  db.run('INSERT INTO memory_policy VALUES(?,?) ON CONFLICT(owner) DO UPDATE SET detail=excluded.detail',owner,JSON.stringify(p));
  db.bump(owner);
}
function vectors(db:Database,owner:string) {
  return db.all<VectorRow>('SELECT * FROM memory_vectors WHERE namespace=? ORDER BY at DESC',namespace(owner));
}
export function retireMemory(db:Database,owner:string) {
  const key=namespace(owner);
  db.run("UPDATE memory_vectors SET state='removing',updated=? WHERE namespace=? AND state!='removing'",Date.now(),key);
  return db.one('SELECT 1 FROM memory_vectors WHERE namespace=?',key) ? key:null;
}
function retire(db:Database,v:VectorRow,now:number) {
  db.run("UPDATE memory_vectors SET state='removing',updated=? WHERE namespace=? AND id=? AND state!='removing'",now,v.namespace,v.id);
}
export function cleanMemory(db:Database,client:Session,now=Date.now()) {
  const {owner}=client,p=policy(db,owner);
  if(!p.version)return;
  let changed=false;
  const live=p.facts.filter(x=>x.expires>now);
  if(live.length!==p.facts.length){p.facts=live;changed=true}
  const rule=memoryBinding(client);
  const lookup=new Map(live.map(f=>[entry(f),f]));
  for(const row of vectors(db,owner)){
    if(row.state==='removing')continue;
    const f=lookup.get(row.passage);
    if(!f||!rule||!eligiblePassage(rule,f)||address(rule)!==row.binding||
       (row.state==='sending'&&row.safe<=now)||!authorizedFact(db,owner,p,f,now)) {
      retire(db,row,now);changed=true;
    }
  }
  if(changed)save(db,owner,p);
}
function allowedPreferences(db:Database,owner:string,p:MemoryPolicy):LengthChoice[] {
  return p.preferences.filter(v=>!p.excluded.includes(v.space)&&allowedSpace(db,owner,v.space));
}
export function memoryCatalog(db:Database,client:Session):MemoryCatalog {
  const {owner}=client,p=policy(db,owner),rule=memoryBinding(client);
  const stamps=vectors(db,owner).map(v=>[v.id,v.state,v.updated]);
  const permitted=allowedPreferences(db,owner,p);
  return {version:p.version,paused:p.paused,excluded:p.excluded.filter(s=>allowedSpace(db,owner,s)),
    preferences:permitted,answerCitation:true,connected:!!rule,...rule&&budget(db,rule,Date.now()),removing:stamps.filter(v=>v[1]==='removing').length,
    ...rule?.documentProof&&{storesText:true as const},
    stamp:digest(canonical({version:p.version,stamps,permitted,linked:!!rule,...rule?.documentProof&&{document:rule.documentProof}}))};
}
function page(db:Database,client:Session,extra:Partial<MemoryPage>={}):MemoryPage {
  const {owner}=client,p=policy(db,owner),rows=vectors(db,owner),checked=Date.now(),rule=memoryBinding(client);
  const facts=p.facts.filter(f=>f.expires>checked).map((f):MemoryMark=>{
    const value=authorizedFact(db,owner,p,f,checked),row=rows.find(v=>v.passage===entry(f));
    return {id:f.id,space:f.link.space,kind:f.link.kind,at:f.at,expires:f.expires,lastUse:f.lastUse,
      state:p.excluded.includes(f.link.space)?'excluded':value?'current':'unavailable',
      ...rule?.documentProof&&{mayStoreText:!!value&&eligiblePassage(rule,f)},
      index:row?.state??'off',indexedAt:row?.at,checkedAt:row?.updated,title:value?.hit.title,
      where:value?.hit.where,size:value?.hit.excerpt.match.length};
  });
  // Inspect and related searches can themselves advance the workspace
  // when they record use. Bind the returned words to the same transaction.
  const bound=extra.results===undefined?{}:db.one<{workspaceCursor:string}>(
    "SELECT generation||'.'||sequence AS workspaceCursor FROM owners WHERE id=?",owner);
  if(!bound)stale();
  return {owner,device:client.device,catalog:memoryCatalog(db,client),facts,checked,...extra,...bound};
}
function fact(p:MemoryPolicy,id:string) {
  const f=p.facts.find(v=>v.id===id);
  if(!f)missing();
  return f;
}
function remember(db:Database,owner:string,c:Mutation,now:number,chars=0,requests=0) {
  db.run('INSERT INTO memory_commands VALUES(?,?,?,?,?,?)',owner,c.operation,digest(canonical(c)),now,chars,requests);
}
function replay(db:Database,owner:string,c:Mutation) {
  const row=db.one<{proof:string}>('SELECT proof FROM memory_commands WHERE owner=? AND id=?',owner,c.operation);
  if(row&&row.proof!==digest(canonical(c)))throw new CarryError(409,'reused','Open the original memory receipt before trying again.');
  return !!row;
}
function search(db:Database,owner:string,p:MemoryPolicy,c:Extract<Command,{query:string}>) {
  return exactMemory(db,owner,p,[...new Set(c.spaces)],c.query);
}
function local(db:Database,client:Session,p:MemoryPolicy,c:Exclude<Command,ProviderCommand>,now:number) {
  const {owner}=client;
  switch(c.kind) {
    case 'list':return page(db,client);
    case 'exact':return page(db,client,search(db,owner,p,c));
    case 'inspect':{
      const f=fact(p,c.fact),value=authorizedFact(db,owner,p,f);
      if(!value)return page(db,client,{notice:'The source changed or access ended. Search the current version again.'});
      if(!p.paused){f.lastUse=now;save(db,owner,p)}
      return page(db,client,{results:[value]});
    }
    case 'pin':{
      if(p.paused||p.excluded.includes(c.link.space))throw new CarryError(409,'paused',paused);
      const value=resolveLink(db,owner,c.link);
      if(!value||value.proof!==c.proof)stale();
      if(p.facts.some(f=>f.proof===c.proof))throw new CarryError(409,'saved','This passage has already been saved.');
      if(p.facts.length>=80)throw new CarryError(409,'full','Forget an older memory before saving another.');
      p.facts.unshift({id:randomUUID(),at:now,link:c.link,proof:c.proof,expires:now+c.days*day});break;
    }
    case 'keep':{
      const f=fact(p,c.fact);
      if(!authorizedFact(db,owner,p,f))stale();
      f.expires=now+c.days*day;break;
    }
    case 'forget':{
      const f=fact(p,c.fact);
      p.facts=p.facts.filter(a=>a.id!==f.id);break;
    }
    case 'exclude':{
      if(!allowedSpace(db,owner,c.space))missing();
      const set=new Set(p.excluded);
      if(c.excluded)set.add(c.space);else set.delete(c.space);
      p.excluded=[...set];break;
    }
    case 'pause':p.paused=c.paused;break;
    case 'prefer':{
      if(!allowedSpace(db,owner,c.space)||p.excluded.includes(c.space))missing();
      p.preferences=p.preferences.filter(v=>v.space!==c.space);
      if(c.minutes)p.preferences.push({space:c.space,minutes:c.minutes,at:now});break;
    }
  }
  remember(db,owner,c,now);
  save(db,owner,p);
  cleanMemory(db,client,now);
  return page(db,client,{operation:c.operation});
}

function access(db:Database,mode:Identity,token:string,owner:string) {
  const client=authorize(db,token,mode);
  if(client.owner!==owner||!['iPhone','iPad'].includes(client.label))missing();
  reconcileBoxAccess(db,client);
  cleanMemory(db,client);
  return client;
}
type Stage={rule:Binding;ns:string;chars:number;text:string;rows:VectorRow[];estimate:number;fact?:MemoryFact};
function plan(db:Database,client:Session,p:MemoryPolicy,c:ProviderCommand):Stage|string {
  const {owner}=client,rule=memoryBinding(client);
  if(!rule)return offline;
  const ns=namespace(owner),now=Date.now();
  const rows=vectors(db,owner).filter(v=>v.binding===address(rule));
  let estimate=rule.documentProof?1:2,text='',f:MemoryFact|undefined,selected:VectorRow[]=[];
  if(c.kind==='check') {
    selected=rows.filter(v=>v.state!=='sending').sort((a,b)=>
      Number(b.state==='removing')-Number(a.state==='removing')||a.updated-b.updated).slice(0,30);
    if(!selected.length)return 'There are no eligible index receipts to check. Check the original connection for pending removals.';
    estimate=selected.some(v=>v.state==='removing')?2:1;
  }else if(p.paused)return paused;
  else if(c.kind==='index'){
    f=fact(p,c.fact);
    const fresh=authorizedFact(db,owner,p,f,now);
    if(!fresh)stale();
    if(!eligiblePassage(rule,f))return 'This passage is outside the approved index scope. Exact lookup is still available.';
    if(c.storeTextProof!==rule.documentProof)
      return 'Check the current storage terms and confirm the selected passage before indexing.';
    if(rows.some(v=>v.passage===entry(f!)))return 'This passage already has an index receipt. Check it before sending again.';
    text=fresh.hit.excerpt.match;
  } else {
    text=c.query;
    const allowed=new Set(p.facts.filter(f=>eligiblePassage(rule,f)&&c.spaces.includes(f.link.space)&&authorizedFact(db,owner,p,f,now)).map(entry));
    selected=rows.filter(v=>allowed.has(v.passage)&&['visible','sent'].includes(v.state));
    if(!selected.length)return 'No current passages are indexed in these projects.';
  }
  const left=budget(db,rule,now);
  if(text.length>left.remainingCharacters||estimate>left.remainingRequests)return full;
  const denial=requestBlock(db,owner,estimate,now,'memory');
  if(denial)return denial+' Exact lookup remains available.';
  return {rule,ns,chars:text.length,text,rows:selected,estimate,fact:f};
}
function fallback(db:Database,client:Session,c:ProviderCommand,notice:string) {
  const p=policy(db,client.owner);
  return page(db,client,{...c.kind==='related'&&search(db,client.owner,p,c),notice,operation:c.operation});
}
function validJob(db:Database,client:Session,job:Stage,p:MemoryPolicy) {
  const rule=memoryBinding(client);
  return rule&&sameRule(rule,job.rule)&&namespace(client.owner)===job.ns&&!p.paused;
}
async function handleIndex(db:Database,api:Index,job:Stage,c:Extract<ProviderCommand,{kind:'index'}>,
                            reopen:()=>Session,signal:AbortSignal) {
  const f=job.fact!,owner=job.rule.owner,passage=entry(f),id=digest(passage+c.operation);
  const values='embed' in api?await api.embed(job.text,'passage',signal):undefined;
  const checked=db.atomic(()=>{
    const client=reopen(),p=policy(db,owner);
    if(!validJob(db,client,job,p))stale();
    const found=authorizedFact(db,owner,p,fact(p,f.id));
    if(!found||found.proof!==f.proof||found.hit.excerpt.match!==job.text)stale();
    const row=db.one<VectorRow>('SELECT * FROM memory_vectors WHERE namespace=? AND id=?',job.ns,id);
    if(row?.state!=='sending')stale();
    return Date.now();
  });
  if(!remoteAllowed('memory'))stale();
  const metadata={owner:job.ns,project:projectKey(owner,f.link.space),
    passage,source:f.proof,version:String(f.link.revision),checked};
  if('upsertDocument' in api) {
    if(c.storeTextProof!==f.proof||job.rule.documentProof!==f.proof)stale();
    await api.upsertDocument(id,job.text,metadata,signal);
  } else {
    if(!values||job.rule.documentProof)stale();
    await api.upsert({id,values,metadata},signal);
  }
  return db.atomic(()=>{
    const client=reopen(),p=policy(db,owner),current=p.facts.find(a=>a.id===f.id);
    const row=db.one<VectorRow>('SELECT * FROM memory_vectors WHERE namespace=? AND id=?',job.ns,id);
    const accepted=current&&validJob(db,client,job,p)&&authorizedFact(db,owner,p,current);
    if(!row||row.state!=='sending'||!accepted||accepted.proof!==f.proof){
      if(row)retire(db,row,Date.now());
      return page(db,client,{operation:c.operation,notice:'Permission or the source changed. This passage was excluded and marked for removal.'});
    }
    db.run("UPDATE memory_vectors SET state='sent',updated=?,safe=0 WHERE namespace=? AND id=?",Date.now(),job.ns,id);
    db.bump(owner);
    return page(db,client,{operation:c.operation,notice:'Pinecone acknowledged the write. Verify visibility with Check index.'});
  });
}
async function related(db:Database,api:Index,job:Stage,c:Extract<ProviderCommand,{kind:'related'}>,
                       reopen:()=>Session,signal:AbortSignal) {
  const owner=job.rule.owner,values='embed' in api?await api.embed(job.text,'query',signal):undefined;
  function eligible() {
    const client=reopen(),p=policy(db,owner);
    if(!validJob(db,client,job,p))stale();
    const visible=new Set(vectors(db,owner).filter(v=>['sent','visible'].includes(v.state)&&v.binding===address(job.rule)).map(v=>v.id));
    const permitted=new Map<string,{row:VectorRow;f:MemoryFact;result:MemoryResult}>();
    for(const f of p.facts){
      if(!eligiblePassage(job.rule,f)||!c.spaces.includes(f.link.space))continue;
      const row=job.rows.find(r=>r.passage===entry(f)&&visible.has(r.id));
      if(!row)continue;
      const result=authorizedFact(db,owner,p,f);
      if(result)permitted.set(row.id,{row,f,result});
    }
    return {client,p,permitted};
  }
  const scope=db.atomic(()=>[...eligible().permitted.values()]);
  if(!scope.length||!remoteAllowed('memory'))stale();
  const projects=[...new Set(scope.map(v=>projectKey(owner,v.f.link.space)))],passages=scope.map(v=>v.row.passage);
  const matches='searchDocuments' in api?await api.searchDocuments(job.text,projects,passages,signal):
    await api.query(values!,projects,passages,signal);
  return db.atomic(()=>{
    const {client,p,permitted}=eligible();
    const exact=search(db,owner,p,c),related:MemoryResult[]=[];
    const now=Date.now();
    for(const {id,score} of matches) {
      const v=permitted.get(id);
      if(!v||!Number.isFinite(score)||score<0.4||score>1.001)continue;
      v.f.lastUse=now;
      db.run("UPDATE memory_vectors SET state='visible',updated=? WHERE namespace=? AND id=? AND state='sent'",now,job.ns,id);
      related.push({...v.result,score,reason:'Related saved passage · checked against original'});
    }
    if(related.length)save(db,owner,p);
    return page(db,client,{...rankResults([...related,...exact.results]),operation:c.operation,
      notice:!related.length?'No related passage was confirmed. Only exact results are shown.':exact.results.length?exact.notice:undefined});
  });
}

// An acknowledgement is not visibility proof. Require a separate read to
// confirm an upsert or absence, retaining a tombstone during uncertain sends.
export async function checkRows(db:Database,api:IndexReceipts,rows:VectorRow[],signal:AbortSignal,allow:()=>void) {
  if(!rows.length)return;
  const ns=rows[0].namespace;
  const removed=rows.filter(v=>v.state==='removing');
  // A write that never reached the provider may have no namespace to
  // delete from. Read those IDs first. If present, request deletion and
  // keep the receipt until a later read verifies absence. At most two
  // requests are made, including when mixed with ordinary receipts.
  const uncertain=removed.some(v=>v.safe>0);
  if(removed.length&&!uncertain) {
    allow();
    await api.remove(removed.map(v=>v.id),signal);
  }
  allow();
  const found=await api.contains(rows.map(v=>v.id),signal);
  if(uncertain) {
    const present=removed.filter(v=>found.has(v.id)).map(v=>v.id);
    if(present.length){
      allow();
      await api.remove(present,signal);
    }
  }
  allow();
  db.atomic(()=>{
    const now=Date.now();
    for(const v of rows){
      const has=found.has(v.id);
      if(v.state==='removing') {
        if(!has&&v.safe<=now)db.run("DELETE FROM memory_vectors WHERE namespace=? AND id=? AND state='removing'",ns,v.id);
        else db.run("UPDATE memory_vectors SET updated=? WHERE namespace=? AND id=? AND state='removing'",now,ns,v.id);
      }else db.run("UPDATE memory_vectors SET state=?,updated=? WHERE namespace=? AND id=? AND state IN ('sent','visible')",
        has?'visible':'sent',now,ns,v.id);
    }
  });
}

export async function memoryAction(db:Database,mode:Identity,token:string,input:MemoryRequest,
                                    connect:MemoryConnector=gatewayMemory(),documents:DocumentConnector=gatewayDocuments()):Promise<MemoryPage> {
  const {owner,command:c}=input;
  const reopen=()=>access(db,mode,token,owner);
  const start=db.atomic(()=>{
    const client=reopen(),p=policy(db,owner);
    if('operation' in c) {
      if(replay(db,owner,c)) {
        if(c.kind==='related')return {reply:fallback(db,client,c,'This request already ran. The query was not sent again.')};
        return {reply:page(db,client,{operation:c.operation,notice:'This request has already been recorded.'})};
      }
      if(c.version!==p.version)stale();
    }
    if(c.kind!=='index'&&c.kind!=='related'&&c.kind!=='check')return {reply:local(db,client,p,c,Date.now())};
    const planned=plan(db,client,p,c);
    return typeof planned==='string'?{reply:fallback(db,client,c,planned)}:{rule:planned.rule};
  });
  if(start.reply)return start.reply;
  if(!start.rule||c.kind!=='index'&&c.kind!=='related'&&c.kind!=='check')stale();
  const rule=start.rule;
  const api=await openIndex(rule,connect,documents).catch(()=>undefined);
  const work=db.atomic(()=>{
    const client=reopen(),p=policy(db,owner);
    if(!api)return {reply:fallback(db,client,c,offline)};
    if(replay(db,owner,c))return {reply:fallback(db,client,c,'This request is already recorded.')};
    if(p.version!==c.version)stale();
    const job=plan(db,client,p,c);
    if(typeof job==='string')return {reply:fallback(db,client,c,job)};
    if(!sameRule(rule,job.rule))stale();
    const now=Date.now();
    remember(db,owner,c,now,job.chars,job.estimate);
    if(job.fact){
      const passage=entry(job.fact),id=digest(passage+c.operation);
      db.run('INSERT INTO memory_vectors VALUES(?,?,?,?,?,?,?,?)',job.ns,id,passage,address(rule),'sending',now,now,now+120_000);
    }
    db.bump(owner);
    return {job};
  });
  if(work.reply)return work.reply;
  if(!api||!work.job)stale();
  const job=work.job,signal=AbortSignal.timeout(55_000);
  try{
    if(c.kind==='index')return await handleIndex(db,api,job,c,reopen,signal);
    if(c.kind==='related')return await related(db,api,job,c,reopen,signal);
    const allow=()=>{
      const client=reopen(),current=memoryBinding(client);
      if(!remoteAllowed('memory')||!current||!sameRule(current,rule))stale();
      return client;
    };
    await checkRows(db,api,job.rows,signal,()=>db.atomic(allow));
    return db.atomic(()=>{
      const client=allow();
      db.bump(owner);
      return page(db,client,{operation:c.operation,notice:'Index receipts checked. Pending removals stay excluded.'});
    });
  }catch{
    if(job.fact)db.atomic(()=>{
      const id=digest(entry(job.fact!)+c.operation);
      db.run("UPDATE memory_vectors SET state='removing',updated=? WHERE namespace=? AND id=? AND state='sending'",Date.now(),job.ns,id);
    });
    return db.atomic(()=>fallback(db,reopen(),c,c.kind==='index'?
      'The write could not be confirmed. This passage stays out of related results. Check pending removals.':offline));
  }
}

// Once an account is erased only opaque vector receipts remain. The operator
// supplies the former binding for this one cleanup pass. Never scan the index
// or accept a caller-supplied vector ID.
export async function removeRetiredMemory(db:Database,raw:string,connect:MemoryConnector=gatewayMemory(),
                                          documents:DocumentConnector=gatewayDocuments()) {
  const rule=binding.parse(JSON.parse(raw));
  const ns=namespace(rule.owner),fingerprint=address(rule);
  if(db.one('SELECT owner FROM memory_policy WHERE owner=?',rule.owner))
    throw new Error('Use the signed-in memory controls for an active workspace.');
  const pending=db.all<VectorRow>(`SELECT * FROM memory_vectors WHERE namespace=? AND binding=? AND state='removing'
    ORDER BY updated LIMIT 30`,ns,fingerprint);
  if(!pending.length)return {attempted:0,remaining:0};
  const api=await openIndex(rule,connect,documents);
  await checkRows(db,api,pending,AbortSignal.timeout(55_000),()=>{});
  const left=db.one<{n:number}>("SELECT count(*) n FROM memory_vectors WHERE namespace=? AND binding=? AND state='removing'",ns,fingerprint)!.n;
  return {attempted:pending.length,remaining:left};
}
