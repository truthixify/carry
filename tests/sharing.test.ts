import { strict as assert } from 'node:assert';
import test,{type TestContext} from 'node:test';
import { randomUUID as id } from 'node:crypto';
import { receiveQuestion, visitorQueue } from '../lib/carry/visitor-inbox.ts';
import { prepare,download } from './interchange.ts';
import { unpack } from '../lib/carry/archive.ts';
import { fixture } from './workspace-fixture.ts';
import { page,png } from './paper-fixture.ts';
import { fileBlock } from '../lib/carry/sources.ts';
import { silence } from './source-files.ts';
import { PDFDocument } from 'pdf-lib';
import { type Command, type Role, type Scope, type Access, type SharedRead, type Invitation, sharingDefaults, latestText } from '../lib/carry/sharing.ts';
import { firstText } from '../lib/carry/contract.ts';
import { CarryError } from '../lib/carry/problem.ts';

const limit=()=>Date.now()+86400_000;
const deny=(fn:()=>unknown,...codes:string[])=>assert.throws(fn,(e:unknown)=>e instanceof CarryError&&codes.includes(e.code));
const point=(block:string,revision:number,start=0,quote='Forty')=>({block,revision,start,quote,end:start+quote.length});
const rights=(i:Invitation):Access=>({invitation:i.invitation,version:i.version});
const all={files:true,downloads:true,recordings:true,history:true,feedback:true};
function seminar(t:TestContext) {
  const f=fixture(t),a=f.device('Web','writer'),b=f.device('iPad','reader'),c=f.device('iPhone','critic'),
    d=f.device('iPhone','editor'),visitor=f.device('Web','visitor');
  type Person=typeof a;
  const space=a.create(undefined,'Water counts');
  const original=a.write(space,'Forty replies in May.','Findings');
  const {note,block}=original;
  const list=(p:Person)=>p.send({action:'sharing',owner:p.owner}).sharing!;
  const input=(p:Person,command:Command)=>({...p.mutation(),action:'collaborate' as const,command});
  const run=(p:Person,command:Command)=>p.send(input(p,command)).receipt!;
  const read=(p:Person,access?:Access,options:Partial<SharedRead>={})=>
    p.send({action:'sharedContent',space,owner:p.owner,note,access,...options}).room!;
  const preview=(p:Person,role:Role,options:Partial<Scope>={})=>a.send({action:'previewShare',owner:a.owner,
    scope:{space,recipient:list(p).address,expires:limit(),role,...sharingDefaults(),...options}}).sharePlan!;
  const send=(p:Person,role:Role,options:Partial<Scope>={})=>{
    const {scope,proof}=preview(p,role,options);
    const receipt=run(a,{kind:'invite',scope,proof});
    return {invitation:receipt.invitation!,version:1};
  };
  const join=(p:Person,role:Role,options:Partial<Scope>={})=>{
    const access=send(p,role,options);
    run(p,{kind:'respond',choice:'accept',access});
    return rights(list(p).invitations.find(i=>i.invitation===access.invitation)!);
  };
  const file=async(name:string,bytes:Buffer,attach=true)=>{
    const file=id();
    await a.upload({...a.mutation(),action:'importSource',space,name,file,bytes:bytes.length,data:bytes.toString('base64')});
    if(attach) a.send({...a.mutation(),action:'attachSource',space,note,file,revision:'1',block:id(),
      base:a.read().notes.find(n=>n.id===note)!.revision});
    return file;
  };
  const revise=(text:string,base:number)=>a.send({...original,base,text,operation:id()});
  const edit=(access:Access,text='Thirty-eight replies.',base=1)=>({kind:'edit' as const,space,note,block,access,text,base});
  const ask=(access?:Access)=>({kind:'question' as const,space,note,access,anchor:point(block,1),text:'What was counted?',publish:true});
  return {f,a,b,c,d,visitor,space,note,block,list,run,input,read,preview,send,join,file,edit,revise,ask};
}

test('imported feedback keeps original words, timestamp and anchor through reply, correction, move, reattachment and export',t=>{
  const {a,space,note,block,list,run,ask,read,revise}=seminar(t);
  const imported={origin:'Typed feedback on page 4',label:'Supervisor',when:Date.now()-168000};
  const question={...ask(),publish:false,imported};
  const thread=run(a,question).thread!;
  const target={space,note,thread};
  const current=()=>read(a).selected!.threads[0];
  assert.deepEqual(list(a).invitations,[]);
  assert.deepEqual(current().messages[0].imported,imported);
  deny(()=>run(a,{...target,kind:'correct',version:1,message:current().messages[0].id,text:'Rewrite the original.'}),'thread_role');
  run(a,{kind:'reply',...target,text:'Visitors.'});
  run(a,{kind:'correct',...target,version:2,message:current().messages[1].id,text:'Survey forms.'});
  revise('In all, Forty replies in May.',1);
  assert.equal(current().anchor.start,8);
  revise('In all, 40 replies in May.',2);
  assert(current().anchor.detached);
  run(a,{...target,kind:'reattach',version:4,anchor:point(block,3,8,'40')});
  run(a,{...target,kind:'status',version:5,resolved:true});
  run(a,{...target,kind:'status',version:6,resolved:false});
  const {cursor,proof}=a.inspect(space,'export',note);
  const report=a.send({action:'exportProject',owner:a.owner,space,note,cursor,proof}).project!;
  assert.deepEqual(report.threads,[current()]);
  assert.equal(current().anchor.quote,'40');
  assert.equal(current().history[0].anchor!.quote,'Forty');
  assert.equal(current().messages[0].text,question.text);
  assert.equal(current().messages[1].text,'Visitors.');
  assert.equal(latestText(current().messages[1]),'Survey forms.');
  assert.equal(current().resolved,false);
  assert.deepEqual(list(a).invitations,[]);
});

test('a linked PDF quote grants no file access and hides its private page coordinates',async t=>{
  const {a,b,c,space,note,block,read,join,file}=seminar(t);
  const pdf=await PDFDocument.create();
  pdf.addPage([300,460]).drawText('Measurements outside the quoted passage.');
  const source=await file('Field measurements.pdf',Buffer.from(await pdf.save()));
  const accepted=a.read().notes.find(row=>row.id===note)!;
  const pointer=id(),fingerprint='a'.repeat(64);
  const blocks=accepted.blocks.map(section=>section.file===source?{...section,pdfCitations:{
    [pointer]:{revision:'1',digest:section.digest,page:0,fingerprint,left:32,top:42,right:200,bottom:500}
  }}:section);
  blocks.push({id:id(),kind:'text',style:'quote',text:'Selected words only.',pdfCitation:pointer});
  a.send({...a.mutation(),action:'save',space,note,block,base:accepted.revision,title:accepted.title,
    text:'Forty replies in May.',blocks,commands:['insert']});
  const viewer=join(b,'viewer'),allowed=join(c,'viewer',{files:true});
  const hidden=read(b,viewer);
  assert.equal(hidden.selected!.hidden,1);
  assert.deepEqual(hidden.selected!.attachments,[]);
  assert(JSON.stringify(hidden).includes('Selected words only.'));
  assert(!JSON.stringify(hidden).includes('Field measurements.pdf'));
  assert(!JSON.stringify(hidden).includes('Measurements outside'));
  assert.throws(()=>read(b,viewer,{file:{id:source,revision:'1',download:false}}),CarryError);
  const visible=read(c,allowed);
  assert.equal(visible.selected!.attachments[0].file,source);
  for(const result of [hidden,visible]){
    assert(!JSON.stringify(result).includes(pointer));
    assert(!JSON.stringify(result).includes(fingerprint));
    assert(!JSON.stringify(result).includes('pdfCitation'));
  }
  assert(JSON.stringify(a.read().notes).includes(pointer));
});

test('three separate roles see a scoped current document while files, notes, history, new work and owner actions stay private',async t=>{
  const {a,b,c,d,visitor,space,note,block,run,read,join,ask,list,file,edit}=seminar(t);
  const secret=a.write(space,'Only in private material','Field diary');
  a.organize(space,{kind:'file',note:secret.note,pinned:false,private:true,tags:[]});
  const previous=run(a,{...ask(),publish:false}).thread;
  const source=await file('observations.txt',Buffer.from('Sensitive source details.'));
  const viewer=join(b,'viewer'),commenter=join(c,'commenter'),editor=join(d,'editor');
  a.write(space,'Only in a later note.','Later note');
  const current=read(b,viewer);
  assert.equal(current.items.length,1);
  assert.equal(current.selected!.hidden,1);
  assert.deepEqual(current.selected!.threads,[]);
  assert.deepEqual(current.selected!.versions,[2]);
  assert(!JSON.stringify(current).match(/Only in|Field diary|observations|Sensitive|Later note|What was counted/));
  assert(!JSON.stringify(b.read()).includes('Forty replies'));
  assert.equal(b.read().spaces.length,0);
  const tryFile=(p:typeof a,access:Access)=>read(p,access,{file:{id:source,revision:'1',download:false}});
  for(const [p,access] of [[b,viewer],[c,commenter],[d,editor]] as const) {
    deny(()=>tryFile(p,access),'share_role');
    deny(()=>read(p,access,{note:secret.note}),'share_closed');
    deny(()=>read(p,access,{revision:1}),'share_role');
    deny(()=>p.send({action:'history',note}),'unavailable');
    deny(()=>p.send({action:'readSource',owner:p.owner,space,file:source,include:'original'}),'unavailable');
    deny(()=>p.inspect(space,'export'),'unavailable');
    deny(()=>run(p,{kind:'withdraw',access}),'share_role');
    deny(()=>run(p,{kind:'role',access,role:'editor'}),'share_role');
    deny(()=>p.send({action:'remove',...p.mutation(),note,base:2}),'unavailable');
  }
  deny(()=>read(visitor,viewer),'share_closed');
  assert.deepEqual(list(visitor).invitations,[]);
  deny(()=>run(b,ask(viewer)),'share_role');
  deny(()=>run(c,edit(commenter,'Replace note',2)),'share_role');
  deny(()=>run(b,edit(viewer,'Replace note',2)),'share_role');
  deny(()=>run(c,{kind:'reply',space,note,thread:previous!,access:commenter,text:'Mine'}),'unavailable');
  const thread=run(c,{...ask(commenter),anchor:point(block,2)}).thread!;
  const first=read(c,commenter).selected!.threads[0];
  assert.match(first.messages[0].by,/^Member/);
  deny(()=>run(d,{kind:'correct',access:editor,space,note,thread,version:1,message:first.messages[0].id,text:'Not mine'}),'thread_role');
  run(c,{kind:'correct',access:commenter,space,note,thread,version:1,message:first.messages[0].id,text:'Which form?'});
  deny(()=>run(c,{kind:'status',access:commenter,space,note,thread,version:2,resolved:true}),'share_role');
  run(d,{kind:'reply',space,note,thread,text:'May form.',access:editor});
  assert.equal(run(d,edit(editor,'Forty forms.',2)).revision,3);
  assert.equal(read(b,viewer).selected!.blocks[0].text,'Forty forms.');
  assert.equal(read(b,viewer).selected!.editedBy,read(d,editor).me);
  assert.equal(firstText(a.read().notes.find(n=>n.id===note)!),'Forty forms.');
});

test('explicit history, original, recording and comment permissions work separately and never expand to new attachments',async t=>{
  const {a,b,c,d,ask,read,run,join,file}=seminar(t);
  run(a,{...ask(),publish:false});
  const doc=await file('linked.txt',Buffer.from('Counted at five.'));
  const recording=await file('noon.wav',silence());
  const other=await file('unlinked.md',Buffer.from('Outside note'),false);
  const reader=join(b,'viewer',{files:true,history:true});
  const researcher=join(c,'viewer',{files:true,downloads:true,feedback:true});
  const listener=join(d,'viewer',{files:true,downloads:true,recordings:true});
  const view=(who:typeof a,access:Access,source:string,download=false)=>
    read(who,access,{file:{id:source,revision:'1',download}}).source!;
  assert.equal(read(b,reader,{revision:1}).selected!.revision,1);
  assert.equal(read(b,reader).selected!.threads.length,0);
  assert.equal(read(c,researcher).selected!.threads[0].messages[0].text,'What was counted?');
  assert.equal(view(b,reader,doc).details?.locations[0].text,'Counted at five.');
  assert.equal(view(b,reader,doc).data,undefined);
  deny(()=>view(b,reader,doc,true),'share_role');
  deny(()=>view(c,researcher,recording,true),'share_role');
  assert.equal(view(c,researcher,doc,true).data,Buffer.from('Counted at five.').toString('base64'));
  assert.equal(view(d,listener,recording,true).data,silence().toString('base64'));
  deny(()=>view(d,listener,other,true),'share_role');
  const late=await file('added-later.txt',Buffer.from('Added later'));
  deny(()=>view(d,listener,late,true),'share_role');
  assert(!JSON.stringify(read(d,listener)).includes('added-later'));
});

test('preview is bound to recipient, role and selected content, and acceptance is single-use for the right account',t=>{
  const {a,b,c,visitor,list,preview,read,send,run,revise,input}=seminar(t);
  const {scope,proof}=preview(b,'viewer');
  assert.deepEqual(list(b).invitations,[]);
  deny(()=>run(a,{kind:'invite',scope:{...scope,role:'editor'},proof}),'changed');
  deny(()=>run(a,{kind:'invite',scope:{...scope,recipient:list(c).address},proof}),'changed');
  revise('An updated note.',1);
  deny(()=>run(a,{kind:'invite',scope,proof}),'changed');
  const access=send(b,'viewer');
  assert.equal(b.read().library!.pendingInvitations,1);
  deny(()=>read(b,access),'share_closed');
  const accept={kind:'respond' as const,access,choice:'accept' as const};
  deny(()=>run(visitor,accept),'share_closed');
  deny(()=>run(a,accept),'share_role');
  const saved=input(b,accept);
  assert.deepEqual(b.send(saved).receipt,b.send(saved).receipt);
  deny(()=>run(b,accept),'share_closed');
  assert.equal(b.read().library!.pendingInvitations,undefined);
  const refused=send(c,'editor');
  run(c,{kind:'respond',access:refused,choice:'decline'});
  deny(()=>run(c,{...accept,access:refused}),'share_closed');
  assert.equal(list(c).invitations[0].state,'declined');
  assert.equal(list(c).invitations[0].summary,undefined);
});

test('expired, withdrawn and downgraded invitations reject unsent work after restart, even when re-invited',t=>{
  t.mock.timers.enable({apis:['Date'],now:Date.now()});
  const {f,a,b,c,d,list,run,send,read,input,join,edit}=seminar(t);
  const expired=send(b,'editor',{expires:Date.now()+8000});
  const withdrawn=send(c,'editor');
  run(a,{kind:'withdraw',access:withdrawn});
  t.mock.timers.tick(9000);
  deny(()=>run(b,{kind:'respond',access:expired,choice:'accept'}),'share_expired');
  deny(()=>run(c,{kind:'respond',access:withdrawn,choice:'accept'}),'share_closed');
  assert.equal(list(b).invitations[0].state,'expired');
  const access=join(d,'editor');
  const queued=input(d,edit(access,'An offline contribution.'));
  run(a,{kind:'role',access,role:'viewer'});
  const view=rights(list(d).invitations[0]);
  assert.equal(read(d,view).role,'viewer');
  assert.throws(()=>d.send(queued),/unsent words in a private draft/);
  deny(()=>run(d,edit(view)),'share_role');
  run(a,{kind:'role',access:view,role:'editor'});
  const updated=rights(list(d).invitations[0]);
  const draft=input(d,edit(updated,'A later offline note.'));
  run(a,{kind:'withdraw',access:updated});
  f.restart();
  const fresh=join(d,'editor');
  assert.notEqual(updated.invitation,fresh.invitation);
  deny(()=>d.send(draft),'share_closed');
  deny(()=>d.send(queued),'share_closed');
  assert.equal(firstText(a.read().notes[0]),'Forty replies in May.');
  assert.equal(draft.command.kind==='edit'&&draft.command.text,'A later offline note.');
});

test('concurrent replies retain order and provenance, one final status wins, and conflicting edits stay in one review',t=>{
  const {f,a,b,c,d,note,space,ask,read,run,input,join,edit}=seminar(t);
  const bAccess=join(b,'editor'),cAccess=join(c,'editor'),dAccess=join(d,'commenter');
  const thread=run(d,ask(dAccess)).thread!;
  const target={thread,space,note};
  const one=input(b,{...target,kind:'reply',access:bAccess,text:'Questionnaire.'});
  const two=input(c,{...target,kind:'reply',access:cAccess,text:'The second form.'});
  b.send(one);c.send(two);b.send(one);
  const result=read(a).selected!.threads[0];
  assert.deepEqual(result.messages.map(m=>m.text),['What was counted?','Questionnaire.','The second form.']);
  assert.equal(new Set(result.messages.map(m=>m.by)).size,3);
  const resolve={...target,kind:'status' as const,version:result.version,resolved:true};
  run(c,{...resolve,access:cAccess});
  deny(()=>run(b,{...resolve,access:bAccess}),'thread_changed');
  const closed=read(d,dAccess).selected!.threads[0];
  assert(closed.resolved);
  assert.equal(closed.history.filter(e=>e.label==='Resolved question').length,1);
  const proposal=input(b,edit(bAccess,'B made a separate edit.'));
  run(c,edit(cAccess,'C made a separate edit.'));
  const review=b.send(proposal).receipt!.review!;
  assert(review);
  f.restart();
  assert.equal(b.send(proposal).receipt!.review,review);
  assert.equal(a.read().reviews.length,1);
  assert.equal(a.read().reviews[0].member,read(b,bAccess).me);
  const resolveEdit={...a.mutation(),action:'resolve' as const,review,base:2,choice:'mine' as const};
  run(a,{kind:'withdraw',access:bAccess});
  deny(()=>a.send(resolveEdit),'share_closed');
  a.send({...resolveEdit,choice:'theirs'});
  assert.equal(firstText(a.read().notes[0]),'C made a separate edit.');
  assert.equal(a.read().reviews.length,0);
});

test('filing privately, archiving or moving cuts access and restoring it never silently reauthorizes a participant',t=>{
  const {a,b,c,space,note,read,run,list,join}=seminar(t);
  const other=a.write(space,'Second note.');
  const access=join(b,'editor');
  const item=join(c,'commenter',{note});
  a.organize(space,{kind:'file',note,private:true,tags:[],pinned:false});
  deny(()=>read(b,access),'share_closed');
  deny(()=>read(c,item),'share_closed');
  const reduced=rights(list(b).invitations[0]);
  assert.equal(read(b,reduced,{note:other.note}).items.length,1);
  a.organize(space,{kind:'file',note,private:false,tags:[],pinned:false});
  deny(()=>read(b,reduced),'share_closed');
  run(b,{kind:'leave',access:reduced});
  assert.equal(list(a).invitations.find(i=>i.invitation===access.invitation)!.state,'left');
  const again=join(b,'viewer');
  a.archive(space);
  a.organize(space,{kind:'restore'});
  deny(()=>read(b,again),'share_closed');
  const single=join(c,'editor',{note});
  const destination=a.create();
  const {proof}=a.inspect(space,'move',note,destination);
  a.organize(space,{kind:'move',note,destination,proof});
  deny(()=>read(c,single),'share_closed');
  assert.deepEqual(c.read().notes,[]);
});

test('private wordings stay out of shared history and ownership transfers',t=>{
  const {f,a,b,c,space,note,block,run,read,send,join,revise}=seminar(t);
  const pad=f.device('iPad','writer'),secret='Tentative field count from my private notes.';
  assert.equal(pad.owner,a.owner);
  revise('Updated field count.',1);
  const review=pad.send({...pad.mutation(),action:'save',note,space,block,base:1,text:secret,title:'Findings'}).receipt?.review;
  assert(review);
  pad.send({...pad.mutation(),action:'resolve',review,base:2,choice:'combine',text:'Recounted.',title:'Findings',keepOriginals:true});
  const request={action:'revision' as const,note,revision:3,originals:true as const};
  assert.equal(pad.send({...request,owner:pad.owner}).originals!.proposed.text,secret);
  const access=join(c,'viewer',all);
  for(const revision of [1,2,3])assert(!JSON.stringify(read(c,access,{revision})).includes(secret));
  deny(()=>c.send({...request,owner:c.owner}),'unavailable');
  const grant=send(b,'transfer',all);
  run(b,{kind:'respond',choice:'takeOwnership',access:grant});
  f.restart();
  assert.equal(b.send({action:'history',note}).history!.length,3);
  assert(!JSON.stringify(b.read()).includes(secret));
  deny(()=>b.send({...request,owner:b.owner}),'unavailable');
  assert.equal(f.db.all('SELECT note FROM merge_proposals').length,0);
  assert.deepEqual(f.db.all('PRAGMA foreign_key_check'),[]);
});

test('transfer needs consent to the same content and moves original versions, threads and local files atomically without old grants',async t=>{
  const {f,a,b,c,space,note,ask,read,run,input,send,join,file,list}=seminar(t);
  run(a,{...ask(),publish:false});
  const bytes=Buffer.from('Invented field counts.');
  const original=await file('draft.txt',bytes);
  const member=join(c,'editor');
  deny(()=>run(a,{kind:'leave',access:member}),'needs_owner');
  const task={id:id(),title:'Check phrasing',done:false,note};
  a.organize(space,{kind:'task',task});
  const grant=send(b,'transfer',all);
  assert.equal(a.read().spaces.length,1);
  assert.equal(b.read().spaces.length,0);
  deny(()=>read(b,grant),'share_closed');
  deny(()=>run(b,{kind:'respond',choice:'accept',access:grant}),'share_role');
  const claiming=input(b,{kind:'respond',choice:'takeOwnership',access:grant});
  const receipt=b.send(claiming).receipt;
  assert.deepEqual(b.send(claiming).receipt,receipt);
  f.restart();
  assert.deepEqual(f.db.all('PRAGMA foreign_key_check'),[]);
  assert.equal(a.read().spaces.length,0);
  assert.equal(a.read().notes.length,0);
  assert.equal(b.read().spaces[0].id,space);
  assert.deepEqual(b.read().spaces[0].organization!.tasks,[task]);
  assert.equal(b.send({action:'history',note}).history!.length,2);
  assert.equal(read(b).selected!.threads[0].messages[0].text,'What was counted?');
  assert.equal(list(b).invitations[0].state,'transferred');
  const request={action:'readSource' as const,space,file:original,include:'original' as const};
  deny(()=>a.send({...request,owner:a.owner}),'retired');
  assert.equal(b.send({...request,owner:b.owner}).sourceFile!.data,bytes.toString('base64'));
  deny(()=>read(c,member),'share_closed');
  assert.equal(list(c).invitations[0].state,'withdrawn');
  assert.equal(b.write(space,'A new follow-up.').base,0);
  deny(()=>a.create(space),'retired');
  assert.throws(()=>f.db.run('DELETE FROM owners WHERE id=?',b.owner),/FOREIGN KEY/);
});

test('stale transfers, private material and destination collisions leave ownership and access intact',t=>{
  const {a,b,note,space,send,preview,run,revise}=seminar(t);
  a.organize(space,{kind:'file',note,tags:[],pinned:false,private:true});
  deny(()=>preview(b,'transfer',all),'transfer_prepare');
  a.organize(space,{kind:'file',note,tags:[],pinned:false,private:false});
  const before=send(b,'transfer',all);
  revise('New paragraph after invitation.',1);
  deny(()=>run(b,{kind:'respond',choice:'takeOwnership',access:before}),'transfer_changed');
  run(a,{kind:'withdraw',access:before});
  b.create(space,'A different course');
  const next=send(b,'transfer',all);
  deny(()=>run(b,{kind:'respond',choice:'takeOwnership',access:next}),'transfer_id');
  assert.equal(a.read().spaces[0].title,'Water counts');
  assert.equal(firstText(a.read().notes[0]),'New paragraph after invitation.');
  assert.equal(b.read().spaces[0].title,'A different course');
  assert.equal(b.read().notes.length,0);
});

test('an independent project copy remaps internal links and inherits no private work, recipients or edits',t=>{
  const {a,b,c,space,note,block,join,read,list,run}=seminar(t);
  const linked=a.write(space,'Published methods.','Methods');
  const secret=a.write(space,'Private diary.','Outside scope');
  a.organize(space,{kind:'file',note:secret.note,private:true,tags:[],pinned:false});
  const ref={id:id(),kind:'link',target:linked.note,text:'Read methods'};
  const original=a.read().notes.find(n=>n.id===note)!;
  a.send({...a.mutation(),action:'save',title:original.title,text:firstText(original),block,note,space,base:1,
    blocks:[...original.blocks,ref],commands:['insert']});
  const editor=join(b,'editor');
  const destination=id();
  const inventory=a.inspect(space,'copy',undefined,destination);
  assert.equal(inventory.excluded,1);
  a.organize(space,{kind:'copy',destination,title:'Seminar version',proof:inventory.proof});
  const copies=a.read().notes.filter(n=>n.space===destination);
  assert.equal(copies.length,2);
  assert(!JSON.stringify(copies).includes('Private diary'));
  assert(!list(b).invitations.some(g=>g.space===destination));
  const fresh=copies.find(n=>n.title===original.title)!;
  const methods=copies.find(n=>n.title===linked.title)!;
  const link=fresh.blocks.find(b=>b.kind==='link')!;
  assert.notEqual(fresh.id,note);
  assert.notEqual(methods.id,linked.note);
  assert.notEqual(link.id,ref.id);
  assert.equal(link.target,methods.id);
  const guest=join(c,'viewer',{space:destination});
  deny(()=>read(b,editor,{space:destination,note:fresh.id}),'share_closed');
  deny(()=>read(c,guest),'share_closed');
  deny(()=>run(c,{kind:'edit',access:guest,space:destination,note:fresh.id,block:fresh.blocks[0].id,base:1,text:'Edit.'}),'share_role');
  a.send({...a.mutation(),action:'save',space:destination,note:fresh.id,block:fresh.blocks[0].id,title:fresh.title,base:1,text:'Edited in the new project.'});
  assert.equal(read(c,guest,{space:destination,note:fresh.id}).selected!.blocks[0].text,'Edited in the new project.');
  assert.equal(read(b,editor).selected!.blocks[0].text,firstText(original));
});

test('a visitor question enters only the separate queue and cannot create an invitation, comment or membership',t=>{
  const {f,a,visitor,list,read,send}=seminar(t);
  const inbox=id();
  const payload={inbox,id:id(),question:'Does the reading room open on Friday?'};
  deny(()=>receiveQuestion(f.db,payload),'unavailable');
  f.db.run('INSERT INTO visitor_inboxes VALUES(?,?,?,1)',inbox,a.owner,limit());
  assert.deepEqual(receiveQuestion(f.db,payload),{id:payload.id,received:true});
  assert.deepEqual(receiveQuestion(f.db,payload),{id:payload.id,received:true});
  assert.deepEqual(visitorQueue(f.db,a).map(q=>q.question),[payload.question]);
  assert.deepEqual(visitorQueue(f.db,visitor),[]);
  assert.deepEqual(list(visitor).invitations,[]);
  assert.deepEqual(read(a).selected!.threads,[]);
  assert(!JSON.stringify(a.read()).includes(payload.question));
  assert(!JSON.stringify(visitor.read()).includes('Forty replies'));
  deny(()=>read(visitor,{invitation:inbox,version:1}),'share_closed');
  const invitation=send(visitor,'commenter');
  deny(()=>receiveQuestion(f.db,{...payload,access:invitation}),'question');
  deny(()=>read(visitor,invitation),'share_closed');
  f.db.run('UPDATE visitor_inboxes SET active=0 WHERE id=?',inbox);
  deny(()=>receiveQuestion(f.db,payload),'unavailable');
});

async function withPaper(t:TestContext) {
  const room=seminar(t);
  const {a,space,note,block,file}=room;
  const photo=await file('Map from sheet.png',Buffer.from(png(),'base64'),false);
  const meta=a.read().library!.files!.find(v=>v.file===photo)!;
  const sheet=page(1),remaining=page(2);
  const text='Forty replies in May.';
  const label='Marker on the first sheet';
  const blocks=[{id:block,kind:'text',text},fileBlock(meta,id(),sheet.id),
    {kind:'sticker',id:id(),page:sheet.id,text:label,x:96,y:432,width:380,height:60},
    {kind:'sticker',id:id(),page:remaining.id,text:'Second sheet visible',x:96,y:170,width:440,height:60}];
  const update=(base:number,removed:boolean,alsoOnSecond=false)=>{
    const saved=a.send({...a.mutation(),action:'save',space,note,block,base,text,title:'Findings',
      blocks:alsoOnSecond?[...blocks,fileBlock(meta,id(),remaining.id)]:blocks,
      pages:[{...sheet,stamp:id(),removed},remaining]});
    assert.equal(saved.receipt?.revision,base+1);
  };
  update(1,false);
  return {...room,photo,label,update};
}

test('removed handwriting, labels and placed photos leave the current share and a later invitation together',async t=>{
  const {b,c,d,note,join,read,preview,photo,label,update}=await withPaper(t);
  const current=join(b,'viewer',{note,files:true,downloads:true});
  const archive=join(c,'viewer',{note,history:true,files:true,downloads:true});
  const original={id:photo,revision:'1',download:true};
  assert(read(b,current,{file:original}).source!.data);
  assert(read(b,current).selected!.blocks.some(p=>p.text===label));
  update(2,true);
  const now=read(b,current).selected!;
  assert.equal(now.sheets.length,1);
  assert(now.blocks.some(p=>p.text==='Second sheet visible'));
  assert(!now.blocks.some(p=>p.text===label),'Label from a removed sheet was shared');
  assert.deepEqual(now.attachments,[]);
  assert.equal(now.hidden,0);
  assert.deepEqual(preview(d,'viewer',{note,files:true}).attachments,[]);
  deny(()=>read(b,current,{file:original}),'share_role');
  deny(()=>read(b,current,{revision:2}),'share_role');
  assert(read(c,archive,{file:original,revision:2}).source!.data);
  const later=join(d,'viewer',{note,files:true,downloads:true});
  assert(!JSON.stringify(read(d,later)).includes('Map from sheet'));
  update(3,false);
  assert(read(b,current,{file:original}).source!.data);
  assert(read(b,current).selected!.blocks.some(p=>p.text===label));
  deny(()=>read(d,later,{file:original}),'share_role');
  update(4,false,true);
  const twice=read(b,current).selected!;
  assert.equal(twice.attachments.length,1);
  assert.equal(twice.hidden,0);
  assert.equal(read(d,later).selected!.hidden,1);
});

test('search and copy follow the visible sheets and keep independent originals or a second placement',async t=>{
  const {a,space,note,file,label,update}=await withPaper(t);
  const find=(query:string)=>a.send({action:'searchWorkspace',owner:a.owner,scope:'active',kind:'all',
    spaces:[space],query}).results!.hits;
  assert.equal(find(label)[0].note,note);
  await file('Independent.txt',Buffer.from('An unrelated observation'),false);
  update(2,true);
  assert.deepEqual(find(label),[]);
  assert.equal(find('Second sheet visible')[0].note,note);
  const check=(one:boolean,expected:string[])=>{
    const destination=one?a.create():id();
    const source=one?note:undefined;
    const plan=a.inspect(space,'copy',source,destination);
    assert.equal(plan.files,expected.length);
    assert.deepEqual((plan.originals??[]).map(f=>f.name).sort(),expected);
    a.organize(space,{kind:'copy',note:source,title:'Observations',destination,proof:plan.proof});
    const data=a.read();
    const copy=data.notes.find(n=>n.space===destination)!;
    assert.deepEqual(data.library!.files!.filter(f=>f.space===destination).map(f=>f.name).sort(),expected);
    assert.equal(copy.pages!.length,1);
    assert(!JSON.stringify(copy).includes(label));
    assert(copy.blocks.some(b=>b.kind==='sticker'&&b.page===copy.pages![0].id&&b.text==='Second sheet visible'));
    assert(!copy.blocks.some(b=>b.kind==='unavailable'));
    const photos=copy.blocks.filter(b=>b.kind==='attachment');
    assert.equal(photos.length,expected.includes('Map from sheet.png')?1:0);
    if(photos.length) assert.equal(photos[0].page,copy.pages![0].id);
  };
  check(false,['Independent.txt']);
  check(true,[]);
  update(3,true,true);
  check(false,['Independent.txt','Map from sheet.png']);
  check(true,['Map from sheet.png']);
  update(4,false);
  assert.equal(find(label)[0].note,note);
});

test('a project ZIP omits removed page originals, reports live access and includes earlier sheets only with history',async t=>{
  const {a,b,c,space,note,join,send,update,label}=await withPaper(t);
  join(b,'viewer',{note,files:true});
  send(c,'viewer',{note});
  update(2,true);
  const exportSheets=async(history:boolean,expected:number)=>{
    const item=await prepare(a,space,{history});
    const report=item.report!;
    assert.equal(report.files,expected);
    assert.equal(report.omissions.find(o=>o.reason==='Access grants and invitations')?.count,2);
    const archive=await unpack(await download(a,item));
    const manifest=JSON.parse(archive.get('manifest.json')!.toString());
    assert.equal(manifest.originals.length,expected);
    const text=[...archive.keys()].join(' ')+Buffer.concat([...archive.values()]).toString();
    assert.equal(text.includes('Map from sheet.png'),expected>0);
    assert.equal(text.includes(label),history);
  };
  await exportSheets(false,0);
  await exportSheets(true,1);
  update(3,true,true);
  await exportSheets(false,1);
});
