import test,{type TestContext} from 'node:test';
import assert from 'node:assert/strict';
import {randomUUID as id,createHash} from 'node:crypto';
import sharp from 'sharp';
import {fixture} from './workspace-fixture.ts';
import type {PaperRequest} from '../lib/carry/paper-twin.ts';
import type {ProjectTask} from '../lib/carry/projects.ts';

type Command=PaperRequest['command'];
type Scan=Extract<Command,{kind:'scan'}>;
const day='2027-01-08';
function paper(t:TestContext,n=5) {
  const f=fixture(t),phone=f.device('iPhone'),pad=f.device('iPad'),owner=phone.owner,space=phone.create();
  const put=(task:ProjectTask)=>pad.organize(space,{kind:'task',task});
  const tasks=()=>phone.read().spaces.find(s=>s.id===space)!.organization!.tasks;
  const read=()=>pad.read().library?.paper;
  const send=(command:Command,device=phone,operation:string=id())=>
    device.send({action:'paper',space,owner,operation,command}).receipt!;
  const create=(title:string)=>{const task={id:id(),title,done:false};put(task);return task};
  const originals=Array.from({length:n},(_,i)=>create('Exercise '+(i+1)));
  const issue=(when=day)=>{
    const batch=id();
    const call={kind:'issue' as const,day:when,batch,cursor:pad.read().cursor,tasks:tasks().filter(t=>!t.done).map(t=>t.id)};
    const accepted=send(call,pad);
    assert.equal(accepted.pageBatch,batch);
    return read()!.pages.filter(v=>v.batch===batch);
  };
  let color=0;
  async function photo() {
    const bytes=await sharp({create:{width:140,height:160,channels:3,background:{r:++color,g:100,b:25}}}).png().toBuffer();
    const digest=createHash('sha256').update(bytes).digest('hex'),file=id();
    await phone.upload({action:'importSource',owner,operation:id(),space,file,bytes:bytes.length,sha256:digest,
      name:'Invented sheet.png',data:bytes.toString('base64')});
    return {file,revision:'1',digest};
  }
  const marked=async(page:string,ticks:number[],ambiguous:number[]=[]):Promise<Scan>=>({
    kind:'scan',scan:id(),page,mapping:'markers',...await photo(),suggestions:[],
    marks:read()!.pages.find(p=>p.id===page)!.rows.map((_,index)=>({index,choice:ticks.includes(index)?'accept':'skip',
      seen:ambiguous.includes(index)?'unclear':ticks.includes(index)?'tick':'blank',confidence:ambiguous.includes(index)?400:980})),
  });
  return {f,space,owner,phone,pad,put,create,originals,issue,photo,marked,read,tasks,send};
}

test('paper pages preserve order, version and identity across reprints and reordered photos',async t=>{
  const s=paper(t,10),pages=s.issue();
  assert.deepEqual(pages.map(p=>[p.number,p.total,p.rows.length]),[[1,2,8],[2,2,2]]);
  assert.notEqual(pages[0].id,pages[1].id);
  assert.deepEqual(pages.flatMap(p=>p.rows.map(row=>row.task)),s.originals.map(t=>t.id));
  const second=s.issue();
  assert.equal(second[0].edition,2);
  assert.notEqual(second[0].id,pages[0].id);
  const early=await s.marked(pages[1].id,[0]);
  s.send(early);
  assert.deepEqual(s.tasks().filter(t=>t.done).map(t=>t.id),[s.originals[8].id]);
  const late=await s.marked(pages[0].id,[0,2,4],[4]);
  s.send(late,s.pad);
  assert.deepEqual(s.tasks().filter(t=>t.done).map(t=>t.id),[0,2,8].map(i=>s.originals[i].id));
  assert.equal(s.read()!.scans[0].rows[4].state,'review');
  assert.equal(s.read()!.scans[0].file,late.file);
  const next=s.issue('2027-01-09');
  assert.deepEqual(next[0].rows.map(r=>r.task),[1,3,4,5,6,7,9].map(i=>s.originals[i].id));
});

test('offline scan reconciles changes, decisions, replay after restart and one exact undo',async t=>{
  const s=paper(t,7),page=s.issue()[0];
  const [a,b,c,d,e,f,g]=s.originals;
  const scan=await s.marked(page.id,[0,1,2,3,4,6],[4]);
  const added=s.create('New on tablet');
  s.put({...b,title:'Edited on tablet'});
  s.pad.organize(s.space,{kind:'dropTask',task:c.id});
  s.put({...d,done:true});
  s.put({...f,done:true});
  s.put({...g,title:'A change'});s.put(g);
  const op=id(),receipt=s.send(scan,s.phone,op);
  s.f.restart();
  assert.deepEqual(s.send(scan,s.phone,op),receipt);
  const accepted=()=>s.read()!.scans.find(x=>x.id===scan.scan)!;
  assert.deepEqual(accepted().rows.map(v=>v.state),['completed','review','removed','already','review','already','review']);
  assert.deepEqual(s.tasks().filter(r=>r.done).map(r=>r.id),[a,d,f].map(t=>t.id));
  assert.equal(s.tasks().find(v=>v.id===added.id)!.done,false);
  assert.equal(accepted().history.length,1);
  assert.throws(()=>s.send({...scan,scan:id()}),{code:'already_scanned'});
  const next=await s.marked(page.id,[0,4]);
  next.marks[4].confidence=899;
  s.send(next,s.pad);
  assert.equal(s.read()!.scans[0].rows[0].state,'already');
  assert.equal(s.read()!.scans[0].rows[4].state,'review');
  const action={kind:'undo' as const,scan:scan.scan,version:1,index:0};
  s.send(action,s.pad);
  assert.equal(s.tasks().find(t=>t.id===a.id)?.done,false);
  assert.throws(()=>s.send(action),{code:'changed'});
  const row=accepted().rows[1];
  const fix:Command={kind:'resolve',scan:scan.scan,index:1,version:2,current:row.current,schedule:row.schedule,title:row.title,choice:'complete'};
  assert.throws(()=>s.send({...fix,title:b.title}),{code:'changed'});
  s.send(fix);
  assert.equal(accepted().rows[1].byHand,true);
  const later=await s.marked(page.id,[0,1,4]);
  s.send(later);
  assert.deepEqual(s.tasks().filter(v=>v.done).map(v=>v.id),[b,d,e,f].map(t=>t.id));
  s.send({kind:'undo',scan:later.scan,index:4,version:1},s.pad);
  assert.deepEqual(s.tasks().filter(v=>v.done).map(v=>v.id),[b,d,f].map(t=>t.id));
  assert.equal(accepted().rows[0].state,'undone');
});

test('freeform notebook and manual assignments require affirmative review, private originals stay scoped',async t=>{
  const s=paper(t,2),page=s.issue()[0];
  const shot=await s.photo();
  const c:Scan={kind:'scan',mapping:'notebook',scan:id(),marks:[],...shot,suggestions:['Draw a freehand diagram','Review estimates']};
  s.send(c);
  assert.equal(s.tasks().length,2);
  const add:Command={kind:'add',task:id(),scan:c.scan,version:1,title:'Revise the measurements',suggestion:1,due:day};
  s.send(add,s.pad);
  assert.equal(s.tasks().length,3);
  assert.throws(()=>s.send({...add,version:2,task:id()}),{code:'changed'});
  const manual=await s.marked(page.id,[0,1]);
  manual.mapping='manual';manual.marks[1].choice='confirmed';
  s.send(manual);
  assert.deepEqual(s.tasks().map(t=>t.done),[false,true,false]);
  const unrelated=s.f.device('iPad','guest');
  assert.equal(unrelated.read().library?.paper,undefined);
  assert.throws(()=>s.send({kind:'undo',scan:manual.scan,version:1,index:1},unrelated));
  const other=s.pad.create();
  assert.throws(()=>s.pad.send({action:'paper',owner:s.owner,operation:id(),space:other,command:{...c,scan:id()}}),{code:'unavailable'});
  assert.throws(()=>s.send({...manual,scan:id(),page:id(),digest:'0'.repeat(64)}),{code:'unavailable'});
  assert.throws(()=>s.send({...manual,scan:id(),page:undefined}),{code:'already_scanned'});
  s.phone.archive(s.space);
  assert.equal(s.read(),undefined);
  assert.throws(()=>s.send({kind:'undo',scan:manual.scan,version:1,index:1}));
});

test('a calendar reschedule invalidates a printed task and a later edit protects against stale undo',async t=>{
  const s=paper(t,1),task=s.originals[0];
  const value={kind:'task' as const,title:task.title,goal:'',minutes:20,estimate:20,split:false,priority:1,private:false,
    reminders:[],needs:[],fixed:false,start:{day,zone:'UTC',minute:600}};
  const event=(version:number,minute:number)=>s.pad.send({...s.pad.mutation(),action:'calendar',
    command:{kind:'set',space:s.space,id:task.id,version,index:0,scope:'series',value:{...value,start:{...value.start,minute}},
      ...!version&&{existingTask:{title:task.title}}}});
  event(0,600);
  const first=s.issue()[0];
  event(1,610);
  s.send(await s.marked(first.id,[0]));
  assert.equal(s.read()!.scans[0].rows[0].state,'review');
  assert.equal(s.tasks()[0].done,false);
  const next=s.issue()[0],scan=await s.marked(next.id,[0]);
  s.send(scan);
  assert.equal(s.tasks()[0].done,true);
  assert.equal(s.pad.read().library!.calendar![0].history.at(-1)?.status,'done');
  s.put({...task,done:true,title:'Renamed after scan'});
  assert.throws(()=>s.send({kind:'undo',scan:scan.scan,version:1,index:0}),{code:'changed'});
  assert.equal(s.tasks()[0].done,true);
});

test('a later change requires a fresh comparison and an ID reused after deletion never inherits a tick',async t=>{
  const s=paper(t,3),page=s.issue()[0],scan=await s.marked(page.id,[0,1,2],[0,1,2]);
  const [a,b,c]=s.originals;
  const replace=(task:ProjectTask)=>{
    s.pad.organize(s.space,{kind:'dropTask',task:task.id});
    s.put(task);
  };
  replace(c);
  s.send(scan);
  const rows=()=>s.read()!.scans[0].rows;
  assert.deepEqual(rows().map(r=>r.state),['review','review','removed']);
  const old=rows()[0];
  replace(b);
  s.put({...a,title:'Read revised worksheet'});
  assert.equal(rows()[0].outdated,true);
  const confirm=(r:typeof old,version:number):Command=>({kind:'resolve',scan:scan.scan,index:0,version,
    choice:'complete',title:r.title,current:r.current,schedule:r.schedule});
  assert.throws(()=>s.send(confirm(old,1)),{code:'changed'});
  s.send({kind:'recheck',scan:scan.scan,version:1,index:0});
  assert.equal(rows()[0].outdated,undefined);
  assert.equal(rows()[0].title,'Read revised worksheet');
  s.send({kind:'recheck',scan:scan.scan,version:2,index:1});
  assert.equal(rows()[1].state,'removed');
  assert.ok(s.tasks().every(t=>!t.done));
  s.send(confirm(rows()[0],3));
  assert.deepEqual(s.tasks().filter(t=>t.done).map(t=>t.id),[a.id]);
  const next=s.issue()[0];
  s.send(await s.marked(next.id,[0,1]));
  assert.ok(s.tasks().every(t=>t.done));
});
