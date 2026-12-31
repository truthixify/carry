import {strict as assert} from 'node:assert';
import {randomUUID as id} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,rmSync,writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {dirname,join} from 'node:path';
import {test,type TestContext} from 'node:test';
import {boxPolicies,configuredBoxes} from '../lib/carry/box-bindings.ts';
import {dispatchWorkspaceSession} from '../lib/carry/preparation-run.ts';
import {allowWorkspacePreparations} from '../lib/carry/preparation-store.ts';
import type {PreparationRequest} from '../lib/carry/preparation.ts';
import {makeBoxProvider,type BoxProvider} from '../lib/carry/box-adapter.ts';
import {connectedBox,MissingBoxGateway,selectedBox} from '../lib/carry/box-gateway.ts';
import {accountAction} from '../lib/carry/account-store.ts';
import {workOSLogin} from '../lib/carry/identity.ts';
import {fixture} from './workspace-fixture.ts';

const entry=(name:string)=>({provider:'box',gateway_base_url:'https://'+name+'.invalid/box'});
const field=entry('field'),lab=entry('lab');
const [first,second]=connectedBox({connections:[field,lab]}).keys();
const binding=(owner:string,connector=first,account='3101234')=>({
  owner,connector,account,file:'41001',folder:'71001',uploadRoute:'/upload/2.0/files/content',
});

test('only distinct connected Box routes are selectable, independent of discovery order',()=>{
  const reordered={connections:[lab,field]};
  assert.equal(selectedBox(reordered,first),field.gateway_base_url);
  assert.equal(selectedBox(reordered,second),lab.gateway_base_url);
  const duplicate={...field,gateway_base_url:field.gateway_base_url+'/2.0/'};
  const restricted={connections:[lab,{...field,provider:'other'},entry('a:b@bad'),entry('bad?arg=1')],
    restricted:[field],available:[field]};
  for(const inventory of [restricted,{connections:[field,duplicate,lab]}]) {
    assert.deepEqual([...connectedBox(inventory).keys()],[second]);
    assert.throws(()=>selectedBox(inventory,first),MissingBoxGateway);
  }
  assert.throws(()=>connectedBox({available:[lab]}),/connection list/);
});

test('operator bindings isolate owners and refuse ambiguous grants, changed targets and incomplete configuration',()=>{
  const a=binding(id()),b=binding(id(),second,'3201234');
  const legacy={CARRY_BOX_OWNER:a.owner,CARRY_BOX_ACCOUNT:a.account,CARRY_BOX_FILE:a.file};
  const options=(...rows:unknown[])=>boxPolicies(a.owner,{...legacy,CARRY_BOX_BINDINGS:JSON.stringify(rows)});
  assert.equal(boxPolicies(a.owner,legacy)[0].option.account,'sprite');
  assert.deepEqual(boxPolicies(b.owner,legacy),[]);
  assert.deepEqual(boxPolicies(a.owner,{...legacy,CARRY_BOX_BINDINGS:'invalid'}),[]);
  const original=options(a,b)[0].option.account;
  assert.match(original,/^sprite-[a-f0-9]{24}$/);
  assert.equal(options(b,a).length,1);
  assert.equal(options(b,a)[0].option.account,original);
  assert.deepEqual(options(b),[]);
  assert.deepEqual(options(a,{...b,account:a.account}),[]);
  assert.deepEqual(options(a,{...b,connector:a.connector}),[]);
  assert.deepEqual(options({...a,uploadRoute:undefined}),[]);
  assert.deepEqual(options({...a,uploadRoute:'https://example.invalid/2.0/files/content'}),[]);
  assert.equal(options({...a,folder:undefined,uploadRoute:undefined})[0].option.folder,undefined);
  for(const change of [{account:b.account},{file:'43001'},{folder:'73001'},{connector:second},{uploadRoute:'/2.0/files/content'}])
    assert.notEqual(options({...a,...change})[0].option.account,original);
  assert.equal(configuredBoxes(JSON.stringify([a,{...b,unexpected:'private'}])).invalid,true);
  assert.equal(configuredBoxes(' '.repeat(65537)).invalid,true);
});

test('Fly upload accepts only the creation endpoint and still requires a new account selection',()=>{
  const a=binding(id());
  const policy=(uploadRoute:string)=>boxPolicies(a.owner,{CARRY_BOX_BINDINGS:JSON.stringify([{...a,uploadRoute}])});
  const [current]=policy('/upload/files/content');
  assert.equal(current.uploadRoute,'/upload/files/content');
  assert.equal(current.option.folder,a.folder);
  assert.notEqual(current.option.account,policy(a.uploadRoute)[0].option.account);
  for(const route of ['/files/content','/upload/files/41001/content','/upload/files/content?version=2',
    '//upload/files/content','/upload/../files/content','/upload/files/content/','/upload/files/content#path',
    'https://upload.box.com/upload/files/content','/other/files/content']) assert.deepEqual(policy(route),[]);
});

// All requests below terminate in memory. Even file, revision, folder and account suffix match.
function setup(t:TestContext) {
  const f=fixture(t),web=f.device(),phone=f.device('iPhone'),other=f.device('iPhone','other');
  const space=web.create();
  other.create(space);
  const note=web.write(space,'For independent review.','Marsh visits');
  const a=binding(web.owner),b=binding(web.owner,second,'3201234');
  const previous=process.env.CARRY_BOX_BINDINGS;
  t.after(()=>{
    if(previous===undefined) delete process.env.CARRY_BOX_BINDINGS;
    else process.env.CARRY_BOX_BINDINGS=previous;
  });
  const configure=(...rows:ReturnType<typeof binding>[])=>{process.env.CARRY_BOX_BINDINGS=JSON.stringify(rows);};
  configure(a,b);
  const inventory={connections:[lab,field]};
  function remote(account:string,count:number) {
    return {account,original:'Place,Responses\nWest,'+count,calls:[] as string[],copies:new Map<string,string>()};
  }
  const west=remote(a.account,40),east=remote(b.account,72);
  const request:typeof fetch=async(input,options)=>{
    const url=new URL(String(input));
    assert.equal(options?.redirect,'manual');
    assert.equal(options?.headers,undefined);
    const box=url.origin==='https://field.invalid'?west:url.origin==='https://lab.invalid'?east:assert.fail('Unexpected host');
    box.calls.push(url.pathname);
    const part=url.pathname;
    if(part==='/box/2.0/users/me') return Response.json({id:box.account});
    if(part==='/box/2.0/folders/71001/items')
      return Response.json({entries:[...box.copies.keys()].map(name=>({id:'82001',name,type:'file'}))});
    if(part==='/box/upload/2.0/files/content') {
      assert.equal(options?.method,'POST');
      const form=options?.body;
      assert(form instanceof FormData);
      const info=JSON.parse(String(form.get('attributes')));
      assert.equal(info.parent.id,'71001');
      const file=form.get('file');
      assert(file instanceof File&&file.name===info.name);
      assert(!box.copies.has(file.name));
      box.copies.set(file.name,await file.text());
      return Response.json({entries:[{id:'82001'}]});
    }
    const file=part.match(/^\/box\/2\.0\/files\/(41001|82001)(\/content)?$/);
    assert(file);
    const [name,body]=file[1]==='41001'?['Responses.csv',box.original]:[...box.copies][0];
    if(file[2]) {
      assert.equal(url.searchParams.get('version'),'101');
      return new Response(body);
    }
    return Response.json({id:file[1],name,size:Buffer.byteLength(body),file_version:{id:'101'},parent:{id:'71001'}});
  };
  const provider=makeBoxProvider(async pin=>{assert(pin);return selectedBox(inventory,pin);},request);
  const choices=web.read().library!.boxOptions!.filter(o=>!o.sample);
  assert.equal(choices.length,2);
  const open=(i:number,device=web)=>device.box(space,{
    kind:'connect',account:choices[i].account,purpose:'Check response count',exportCopies:true,
  },provider);
  const find=(query:string)=>phone.send({action:'findSources',space,owner:phone.owner,query}).matches!.map(m=>m.file);
  const preview=async(connection:string)=>{
    const response=await web.box(space,{kind:'preview',connection,note:note.note,base:1,name:'Reading'});
    const decision=response.receipt!.decision!;
    phone.send({action:'decision',space,...phone.mutation(),command:{kind:'respond',decision,choice:'approve',version:1}});
    return decision;
  };
  const state=(decision:string)=>phone.read().library!.decisions!.find(d=>d.id===decision)!.state;
  const reload=(connection:string)=>phone.box(space,{kind:'refresh',connection},provider);
  const transfer=(decision:string)=>web.transfer(space,decision,provider);
  return {a,b,f,configure,space,web,phone,other,inventory,west,east,choices,open,find,preview,state,reload,transfer,provider};
}

test('file details verify a single authorized gateway and expose neither connector credentials nor file contents',async t=>{
  const s=setup(t),account=s.choices[0].account;
  const {cursor}=s.phone.read();
  assert.equal(s.phone.read().library!.boxInspection,true);
  const info=await s.phone.inspectBox(s.space,account,s.provider);
  assert.deepEqual(s.west.calls,['/box/2.0/users/me','/box/2.0/files/41001']);
  assert.deepEqual(s.east.calls,[]);
  assert.deepEqual(Object.keys(info).sort(),['account','bytes','item','name','proof','revision']);
  assert.equal(info.name,'Responses.csv');
  assert.equal(info.bytes,Buffer.byteLength(s.west.original));
  assert.match(info.proof,/^[a-f0-9]{64}$/);
  assert(!JSON.stringify(info).includes(s.a.connector));
  assert.equal(s.web.read().cursor,cursor);
  assert.equal(s.web.read().library!.files?.length??0,0);
  assert.equal(s.web.read().library!.box?.length??0,0);
  const op=id();
  const command={kind:'connect' as const,account,selection:info.proof,purpose:'Check a count',exportCopies:true};
  const first=await s.phone.box(s.space,command,s.provider,op);
  assert.equal(first.receipt?.fileRevision,'101');
  assert.deepEqual((await s.phone.box(s.space,command,s.provider,op)).receipt,first.receipt);
  assert.equal(s.west.calls.filter(path=>path.endsWith('/content')).length,1);
  assert.equal(s.west.copies.size,0);
  await assert.rejects(s.phone.inspectBox(s.space,account,s.provider),{code:'box_duplicate'});
});

test('metadata selection cannot cross owners, projects, accounts or a changed provider file',async t=>{
  const s=setup(t),account=s.choices[0].account;
  await assert.rejects(s.other.inspectBox(s.space,account,s.provider),{status:404});
  assert.deepEqual(s.west.calls,[]);
  const info=await s.phone.inspectBox(s.space,account,s.provider);
  const command={kind:'connect' as const,account,selection:info.proof,purpose:'Check a count',exportCopies:false};
  await assert.rejects(s.phone.box(s.web.create(),command,s.provider),{code:'box_changed'});
  await assert.rejects(s.phone.box(s.space,{...command,account:s.choices[1].account},s.provider),{code:'box_changed'});
  s.west.original+='\\nNorth,12';
  await assert.rejects(s.phone.box(s.space,command,s.provider),{code:'box_changed'});
  assert(![...s.west.calls,...s.east.calls].some(path=>path.endsWith('/content')));
  assert.equal(s.web.read().library!.box?.length??0,0);
  s.configure(s.b);
  await assert.rejects(s.web.inspectBox(s.space,account,s.provider),{status:404});
  assert(![...s.west.calls,...s.east.calls].some(path=>path.endsWith('/content')));
});

test('withdrawing a grant during a details request returns no file name and creates no connection',async t=>{
  const s=setup(t);
  await assert.rejects(s.phone.inspectBox(s.space,s.choices[0].account,async(...args)=>{
    const adapter=await s.provider(...args);
    return {...adapter,async inspect(){
      const item=await adapter.inspect();
      s.configure(s.b);
      return item;
    }};
  }),{status:404});
  assert.equal(s.web.read().library!.box?.length??0,0);
  assert(!s.west.calls.some(path=>path.endsWith('/content')));
});

test('two simulated Sprite gateways with identical filenames stay separate through removal, restart and approved copy',async t=>{
  const s=setup(t);
  assert(!s.other.read().library!.boxOptions!.some(o=>!o.sample));
  await assert.rejects(s.open(0,s.other));
  assert.equal(s.west.calls.length+s.east.calls.length,0);
  const left=(await s.open(0)).receipt!,right=(await s.open(1)).receipt!;
  assert.notEqual(s.choices[0].label,s.choices[1].label);
  assert.deepEqual(s.find('40'),[left.file]);
  assert.deepEqual(s.find('72'),[right.file]);
  const visible=JSON.stringify(s.web.read());
  for(const value of [field.gateway_base_url,lab.gateway_base_url,s.a.account,s.b.account,first,second])
    assert(!visible.includes(value));
  const revoked=await s.preview(left.connection!),approved=await s.preview(right.connection!);
  s.inventory.connections=[lab];
  const calls=s.west.calls.length;
  await s.reload(left.connection!);
  s.f.restart();
  assert.equal(s.state(revoked),'changed');
  assert.equal(s.state(approved),'approved');
  assert.equal(s.phone.read().library!.box!.find(b=>b.id===left.connection)!.status,'revoked');
  assert.deepEqual(s.find('40'),[]);
  assert.throws(()=>s.phone.send({action:'readSource',owner:s.web.owner,space:s.space,file:left.file!,include:'details'}),/no longer available/);
  await assert.rejects(s.transfer(revoked));
  await assert.rejects(s.reload(left.connection!));
  assert.equal(s.west.calls.length,calls);
  assert.equal(s.west.copies.size,0);
  await s.reload(right.connection!);
  assert.deepEqual(s.find('72'),[right.file]);
  await s.transfer(approved);
  s.f.restart();
  await s.transfer(approved);
  assert.equal(s.state(approved),'completed');
  assert.equal(s.east.copies.size,1);
  assert.equal(s.east.calls.filter(p=>p.includes('/upload/')).length,1);
  assert.equal([...s.east.copies.values()][0],'Marsh visits\n\nFor independent review.');
  assert.equal(s.east.original,'Place,Responses\nWest,72');
});

test('removing one local binding hides its retained original before another read, search or queued delivery',async t=>{
  const s=setup(t);
  const left=(await s.open(0)).receipt!,right=(await s.open(1)).receipt!;
  const pending=await s.preview(left.connection!);
  const calls=s.west.calls.length;
  s.configure(s.b);
  s.f.restart();
  assert.throws(()=>s.web.send({action:'readSource',owner:s.web.owner,space:s.space,file:left.file!,include:'original'}),/no longer available/);
  assert.deepEqual(s.find('40'),[]);
  assert.deepEqual(s.find('72'),[right.file]);
  assert.equal(s.state(pending),'changed');
  await assert.rejects(s.transfer(pending));
  s.configure(s.a,s.b);
  await assert.rejects(s.reload(left.connection!),/Remove this connection/);
  assert.deepEqual(s.find('40'),[]);
  assert.equal(s.west.calls.length,calls);
  assert.equal(s.west.copies.size,0);
});

test('a reassigned gateway cannot read file metadata or upload under the prior account',async t=>{
  const s=setup(t);
  s.west.account=s.b.account;
  await assert.rejects(s.open(0),/permission ended/);
  assert.deepEqual(s.west.calls,['/box/2.0/users/me']);
  s.west.account=s.a.account;
  const left=(await s.open(0)).receipt!;
  const approved=await s.preview(left.connection!);
  s.west.account=s.b.account;
  s.west.calls.length=0;
  await s.transfer(approved);
  assert.equal(s.state(approved),'failed');
  assert.deepEqual(s.west.calls,['/box/2.0/users/me']);
  assert.equal(s.east.calls.length+s.west.copies.size,0);
});

test('the private operator check reports counts without disclosing gateways, bindings or restricted accounts',t=>{
  const bin=mkdtempSync(join(tmpdir(),'carry-inventory-'));
  t.after(()=>rmSync(bin,{recursive:true}));
  const owner=id(),a=binding(owner),b=binding(owner,second,'3201234');
  const sample={connections:[field],restricted:[lab],available:[lab]};
  writeFileSync(join(bin,'sprite-env'),[
    '#!/usr/bin/env node',
    'if(process.argv.slice(2).join(" ")!=="connectors list") process.exit(2);',
    'console.log('+JSON.stringify(JSON.stringify(sample))+');',
  ].join('\n'),{mode:0o700});
  function run(rows:unknown[],args=['--check']) {
    const result=spawnSync(process.execPath,['scripts/box-connections.ts',...args],{
      env:{NODE_ENV:'test',PATH:bin+':'+dirname(process.execPath),CARRY_BOX_BINDINGS:JSON.stringify(rows)},encoding:'utf8',
    });
    const output=result.stdout+result.stderr;
    for(const value of [field.gateway_base_url,lab.gateway_base_url,a.account,b.account,owner,second]) assert(!output.includes(value));
    if(args.length) assert(!output.includes(first));
    return {code:result.status,output:output.trim()};
  }
  assert.deepEqual(run([],[]),{code:0,output:first});
  assert.equal(run([a]).code,0);
  const missing=run([a,b]);
  assert.equal(missing.code,1);
  assert.match(missing.output,/Matched 1 of 2/);
  assert.equal(run([a,a]).code,1);
});

test('withdrawing one simulated grant invalidates an in-progress owner archive before its next byte',async t=>{
  const s=setup(t);
  const token=workOSLogin(s.f.db,{subject:'invented-1',name:'Invented',providerSession:id(),authenticatedAt:Date.now()},'iPhone');
  const {owner}=s.phone;
  await s.open(0,s.phone);
  await s.open(1,s.phone);
  const make=()=>{
    const info=accountAction(s.f.db,'workos',token,{kind:'read'}).reply.accountInfo!;
    return accountAction(s.f.db,'workos',token,{kind:'personalCopy',owner,revision:info.revision,
      spaces:[s.space],inbox:false,audio:false,history:false}).reply.personalCopy!;
  };
  const before=make(),calls=s.west.calls.length;
  assert.equal(before.originals,2);
  s.configure(s.b);
  s.f.restart();
  assert.throws(()=>accountAction(s.f.db,'workos',token,{kind:'copyBytes',owner,copy:before.id,offset:0}),{code:'copy_stale'});
  s.configure(s.a,s.b);
  const after=make();
  assert.equal(after.originals,1);
  assert(after.omissions.some(o=>o.reason==='Inaccessible originals'&&o.count===1));
  assert.equal(s.west.calls.length,calls);
  assert.deepEqual(s.find('40'),[]);
});

test('reviewing a changed Box requirement updates only the chosen open task after a fresh provider check',async t=>{
  const s=setup(t),{phone,space,f}=s,owner=phone.owner;
  const tablet=f.device('iPad');
  const grant={owner,origin:'https://reading-test.sprites.app',binding:id(),until:Date.now()+90_000,ceilingCents:5};
  for(const [key,value] of Object.entries({CARRY_IDENTITY:'workos',CARRY_APP_ENV:'integration',
      CARRY_ORIGIN:grant.origin,CARRY_WORKSPACE_PREPARATION:JSON.stringify(grant)})){
    const original=process.env[key];
    process.env[key]=value;
    t.after(()=>{if(original===undefined)delete process.env[key];else process.env[key]=original;});
  }
  allowWorkspacePreparations(f.db,owner);
  const schedule=()=>phone.read().library!.schedule!;
  const send=(command:PreparationRequest['command'])=>tablet.send({action:'prepareSession',...tablet.mutation(),command});
  send({kind:'permission',version:schedule().version,enabled:true});
  const file=(await s.open(0,tablet)).receipt!.file!;
  const previous={file,revision:'101',part:0,start:0,end:4};
  const note=phone.write(space,'Keep this note.').note;
  const task={id:id(),title:'Check West',source:previous,due:'2037-03-18',done:false,note};
  const other={id:id(),title:'Check the map',done:false};
  phone.organize(space,{kind:'task',task});
  phone.organize(space,{kind:'task',task:other});
  const request=send({kind:'schedule',space,file,revision:'101',followRevision:true,policy:schedule().version,
    runAt:0,minutes:20,zone:'UTC',outcome:'Check the count'}).receipt!.preparation!;
  let updated=Buffer.from('Place,Responses\nWest,38\nSubmission due 2037-03-20,40');
  let version='102';
  const gateway:BoxProvider=async(...args)=>{
    const bound=await s.provider(...args);
    return {...bound,inspect:async()=>({...await bound.inspect(),revision:version,size:updated.length}),
      download:async item=>{assert.equal(item.revision,version);return updated}};
  };
  assert.equal(await dispatchWorkspaceSession(f.db,owner,request,gateway),'review');
  const job=schedule().jobs[0];
  assert.equal(job.previousRevision,'101');
  assert.equal(job.revision,'102');
  const source={...previous,revision:'102',start:7,end:9};
  const revision={kind:'reviseTask' as const,job:job.id,version:job.version,task:task.id,previous,source,
    title:'Confirm 38 responses',cursor:phone.read().cursor};
  const call=(change:Partial<typeof revision>={}):PreparationRequest=>({
    action:'prepareSession',...phone.mutation(),command:{...revision,...change},
  });
  const tasks=()=>tablet.read().spaces.find(p=>p.id===space)!.organization!.tasks;
  assert.throws(()=>phone.send(call()),{code:'brief_unchecked'});
  await assert.rejects(phone.reviewPlan(call({task:other.id}),gateway));
  await assert.rejects(phone.reviewPlan(call({previous:{...previous,start:1}}),gateway));
  await assert.rejects(phone.reviewPlan(call({source:previous}),gateway));
  await assert.rejects(phone.reviewPlan(call({source:{...source,file:id()}}),gateway));
  await assert.rejects(phone.reviewPlan(call({source:{...source,end:99}}),gateway));
  await assert.rejects(s.other.reviewPlan(call(),gateway));
  assert.deepEqual(tasks(),[task,other]);
  const rival={...task,title:'Independent change on iPad'};
  const concurrent:BoxProvider=async(...args)=>{
    const active=await gateway(...args);
    return {...active,inspect:async()=>{
      tablet.organize(space,{kind:'task',task:rival});
      return active.inspect();
    }};
  };
  await assert.rejects(phone.reviewPlan(call(),concurrent));
  assert.deepEqual(tasks(),[rival,other]);
  const approved=call({cursor:phone.read().cursor});
  const receipt=(await phone.reviewPlan(approved,gateway)).receipt!;
  assert.equal(receipt.preparation,request);
  f.restart();
  assert.deepEqual(tasks(),[{...task,title:revision.title,source},other]);
  assert.equal(schedule().jobs[0].state,'review');
  assert.equal(schedule().jobs[0].task,undefined);
  assert.equal(tablet.read().notes.find(n=>n.id===note)!.revision,1);
  // The user can carry an existing task into the kept plan without creating
  // another task, changing its deadline or losing the plan's own citation.
  const current=()=>({job:job.id,version:schedule().jobs[0].version});
  const link=(target=task.id,spot=source):PreparationRequest=>({
    action:'prepareSession',...tablet.mutation(),
    command:{kind:'linkTask',...current(),task:target,source:spot,cursor:tablet.read().cursor},
  });
  await assert.rejects(tablet.reviewPlan(link(),gateway));
  await phone.reviewPlan({action:'prepareSession',...phone.mutation(),command:{kind:'review',choice:'keep',...current()}},gateway);
  const kept=schedule().jobs[0];
  const staleRequest=link();
  phone.organize(space,{kind:'task',task:{...other,title:'Check both maps'}});
  await assert.rejects(tablet.reviewPlan(staleRequest,gateway),{code:'changed'});
  await assert.rejects(tablet.reviewPlan(link(other.id),gateway));
  await assert.rejects(tablet.reviewPlan(link(task.id,previous),gateway));
  await assert.rejects(s.other.reviewPlan(link(),gateway));
  assert.throws(()=>tablet.send(link()),{code:'brief_unchecked'});
  const original=tasks(),choose=link();
  const result=(await tablet.reviewPlan(choose,gateway)).receipt;
  assert.equal(result?.preparation,request);
  f.restart();
  const linked=schedule().jobs[0];
  assert.equal(linked.task,task.id);
  assert.deepEqual(linked.linkedSource,source);
  assert.deepEqual(linked.plan,kept.plan);
  assert.deepEqual(tasks(),original);
  assert.deepEqual((await tablet.reviewPlan(choose,gateway)).receipt,result);
  await assert.rejects(tablet.reviewPlan(link(),gateway));
  await assert.rejects(phone.reviewPlan({action:'prepareSession',...phone.mutation(),command:{kind:'makeTask',...current()}},gateway));
  assert.equal(linked.plan?.deadline,'2037-03-20');
  assert.equal(schedule().deadlineRevision,true);
  const value={kind:'task' as const,title:revision.title,note,goal:linked.outcome,
    start:{day:'2037-03-15',zone:'America/New_York',minute:600},due:{day:task.due,zone:'UTC'},
    priority:2,minutes:35,estimate:60,fixed:true,split:false,reminders:[15,120],needs:[],private:false};
  tablet.send({action:'calendar',...tablet.mutation(),command:{kind:'set',id:task.id,space,version:0,
    index:0,scope:'series',value,existingTask:{title:revision.title,due:task.due,note,source}}});
  const previousDate=phone.read().library!.calendar![0];
  const dateChange=()=>({kind:'reviseDeadline' as const,...current(),task:task.id,cursor:phone.read().cursor,
    calendarVersion:previousDate.version,previous:task.due,day:'2037-03-20',source:linked.plan!.source});
  const adjust=(alter:Partial<ReturnType<typeof dateChange>>={}):PreparationRequest=>({
    action:'prepareSession',...phone.mutation(),command:{...dateChange(),...alter},
  });
  assert.throws(()=>phone.send(adjust()),{code:'brief_unchecked'});
  for(const bad of [{task:other.id},{calendarVersion:2},{previous:'2037-03-16'},{day:'2037-03-19'},{source}])
    await assert.rejects(phone.reviewPlan(adjust(bad),gateway));
  await assert.rejects(s.web.reviewPlan(adjust(),gateway));
  await assert.rejects(s.other.reviewPlan(adjust(),gateway));
  assert.deepEqual(tablet.read().library!.calendar![0],previousDate);
  const move=adjust(),accepted=(await phone.reviewPlan(move,gateway)).receipt!;
  f.restart();
  const [changed]=tablet.read().library!.calendar!;
  assert.equal(changed.id,task.id);
  assert.equal(changed.version,previousDate.version+1);
  assert.equal(changed.last,move.operation);
  assert.deepEqual(changed.segments[0].value,{...value,due:{...value.due,day:'2037-03-20'}});
  assert.deepEqual(tasks(),[{...original[0],due:'2037-03-20'},original[1]]);
  assert.deepEqual((await tablet.reviewPlan(move,gateway)).receipt,accepted);
  await assert.rejects(tablet.reviewPlan(adjust(),gateway));
  tablet.send({action:'calendar',...tablet.mutation(),command:{kind:'undo',space,id:task.id,
    version:changed.version,change:move.operation}});
  assert.deepEqual(phone.read().library!.calendar![0].segments,previousDate.segments);
  assert.deepEqual(tasks(),original);
  version='103';
  const checks=s.west.calls.length;
  assert.deepEqual((await phone.reviewPlan(approved,gateway)).receipt,receipt);
  assert.equal(s.west.calls.length,checks);
  const another={...task,id:id()};
  tablet.organize(space,{kind:'task',task:another});
  await assert.rejects(phone.reviewPlan(call({task:another.id,cursor:phone.read().cursor,version:schedule().jobs[0].version}),gateway),
    {code:'brief_changed'});
  assert.deepEqual(tasks().at(-1),another);
  assert.equal(schedule().jobs[0].state,'blocked');

  // A new deadline, but the selected requirement and its coordinates
  // are identical. A source-only approval must leave calendar Undo intact.
  const beforeRefresh=phone.read().library!.calendar![0];
  const time={action:'calendar' as const,...phone.mutation(),command:{kind:'set' as const,id:task.id,space,
    version:beforeRefresh.version,index:0,scope:'series' as const,value:{...value,minutes:45}}};
  phone.send(time);
  const withUndo=tablet.read().library!.calendar![0];
  assert.equal(withUndo.last,time.operation);
  const next=send({kind:'schedule',space,file,revision:'102',followRevision:true,policy:schedule().version,
    runAt:0,minutes:20,zone:'UTC',outcome:'Check the extension'}).receipt!.preparation!;
  updated=Buffer.from('Place,Responses\nWest,38\nSubmission due 2037-03-25,40');
  assert.equal(await dispatchWorkspaceSession(f.db,owner,next,gateway),'review');
  const extension=schedule().jobs.find(j=>j.id===next)!;
  assert.equal(extension.plan?.deadline,'2037-03-25');
  const currentSource={...source,revision:'103'};
  const refresh=call({job:next,version:extension.version,previous:source,source:currentSource,cursor:phone.read().cursor});
  const refreshed=(await phone.reviewPlan(refresh,gateway)).receipt;
  f.restart();
  assert.deepEqual(tablet.read().library!.calendar![0],withUndo);
  assert.deepEqual(tasks()[0],{...original[0],source:currentSource});
  assert.deepEqual((await phone.reviewPlan(refresh,gateway)).receipt,refreshed);
  assert.throws(()=>tablet.send({action:'calendar',...tablet.mutation(),command:{kind:'undo',space,id:task.id,
    version:beforeRefresh.version,change:time.operation}}),{code:'changed'});
  tablet.send({action:'calendar',...tablet.mutation(),command:{kind:'undo',space,id:task.id,
    version:withUndo.version,change:time.operation}});
  assert.deepEqual(phone.read().library!.calendar![0].segments,beforeRefresh.segments);
  assert.deepEqual(tasks()[0],{...original[0],source:currentSource});

  // The same offsets in a new revision are insufficient. Even if the
  // student keeps a custom title, a different passage invalidates stale Undo.
  const timeAgain={...time,...phone.mutation(),command:{...time.command,version:phone.read().library!.calendar![0].version}};
  phone.send(timeAgain);
  const scheduled=tablet.read().library!.calendar![0];
  assert.equal(scheduled.last,timeAgain.operation);
  const correction=send({kind:'schedule',space,file,revision:'103',followRevision:true,policy:schedule().version,
    runAt:0,minutes:20,zone:'UTC',outcome:'Check the corrected count'}).receipt!.preparation!;
  version='104';
  updated=Buffer.from('Place,Responses\nWest,37\nSubmission due 2037-03-25,40');
  assert.equal(await dispatchWorkspaceSession(f.db,owner,correction,gateway),'review');
  const newest=schedule().jobs.find(j=>j.id===correction)!;
  const changedSource={...currentSource,revision:version};
  await phone.reviewPlan(call({job:correction,version:newest.version,previous:currentSource,source:changedSource,
    cursor:phone.read().cursor}),gateway);
  const invalidated=tablet.read().library!.calendar![0];
  assert.equal(invalidated.last,undefined);
  assert.equal(invalidated.version,scheduled.version+1);
  assert.deepEqual(invalidated.segments,scheduled.segments);
  assert.throws(()=>tablet.send({action:'calendar',...tablet.mutation(),command:{kind:'undo',space,id:task.id,
    version:invalidated.version,change:timeAgain.operation}}),{code:'changed'});
  assert.deepEqual(tasks()[0],{...original[0],source:changedSource});
});
