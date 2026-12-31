// Only the isolated simulator app receives the imported fixture.
// The actual app generates and verifies the draft, pins and markup.
import { strict as assert } from 'node:assert';
import {Devices} from './devices.ts';
import {freshStore,sim,store} from './apple-simulators.ts';
import { randomUUID, createHash } from 'node:crypto';
import { existsSync, mkdirSync, writeFileSync, readFileSync } from 'node:fs';
import { join,resolve } from 'node:path';
import { PDFDocument } from 'pdf-lib';

process.umask(0o077);
const id=process.env.CARRY_RECOVERY_PAD??process.env.CARRY_STUDY_PAD;
assert(id);
process.env.CARRY_RECOVERY_PAD=id;
const confirm=process.argv[2]==='--confirm';
const resume=process.argv[3]||process.env.CARRY_TEST_RUN;
if(confirm)assert(resume,'Supply this study run’s identifier to check prior results.');
const source=process.env.CARRY_RECOVERY_XCTESTRUN!;
const lane=new Devices(source,confirm?resume:undefined);
await lane.checkApple(['iPad']);
if(!confirm){
  freshStore(id,lane.run);
  if(!store(id,lane.run))sim('install',id,resolve(source,'..','Debug-iphonesimulator','Carry.app'));
  console.log('Isolated study run',lane.run);
}
function paths() {
  const root=store(id!,lane.run);
  assert(root);
  const book=join(root,'local.json');
  if(existsSync(book))assert.equal(JSON.parse(readFileSync(book,'utf8')).account,undefined);
  return {book,folder:join(root,'Inbox','guest'),fixture:join(root,'study-fixture.json')};
}

function verify(){
  // Xcode can move the data container while updating the same bundle.
  const {book,folder,fixture}=paths();
  const {key,hash}=JSON.parse(readFileSync(fixture,'utf8'));
  assert.equal(createHash('sha256').update(readFileSync(join(folder,key+'.data'))).digest('hex'),hash);
  const state=JSON.parse(readFileSync(book,'utf8'));
  const pane=state.study.panes.guest;
  assert.equal(pane.source.file,key);
  assert.equal(pane.page,1);
  assert.equal(pane.visible,true);
  const records=Object.values(state.study.marks) as Record<string,{caption:string;ink?:string}>[];
  assert(records.some(r=>r['1']?.caption==='Chart at noon'));
  assert(state.drafts.some((d:{write:{text:string}})=>d.write.text==='Twelve herons.'));
  console.log('Reopened the original PDF on page two beside the same unsent paragraph, with a separate saved page note.');
}
if(!confirm){
  const {folder,fixture}=paths();
  mkdirSync(folder,{recursive:true,mode:0o700});
  if(!existsSync(fixture)){
    const pdf=await PDFDocument.create();
    for(const title of ['North bend','South bend']){
      const page=pdf.addPage([448,540]);
      page.drawText(title,{x:50,y:430,size:24});
      page.drawText('Estimated river depth',{x:50,y:375,size:13});
      for(let i=0;i<5;i++)page.drawRectangle({x:60+54*i,y:90,width:40,height:75+i*25});
    }
    const bytes=await pdf.save();
    const key=randomUUID();
    const hash=createHash('sha256').update(bytes).digest('hex');
    const meta={id:key,sha256:hash,name:'River chart.pdf',bytes:bytes.length,capturedAt:Date.now(),origin:'picked'};
    const options={flag:'wx',mode:0o600};
    writeFileSync(join(folder,key+'.data'),bytes,options);
    writeFileSync(join(folder,key+'.json'),JSON.stringify(meta),options);
    writeFileSync(fixture,JSON.stringify({key,hash}),options);
  }
  await lane.apple('iPad','testReadBesideDraftAndReopen','StudyHandoff');
}
verify();
