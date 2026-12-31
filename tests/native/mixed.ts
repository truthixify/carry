// Run against two Apple simulators and a browser. Keep the evidence local and omit document bodies.
import { strict as assert } from 'node:assert';
import { randomUUID as id } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileBlock, linkedFile } from '../../lib/carry/sources.ts';
import { fieldFiles } from '../source-files.ts';
import { chromium, expect } from '@playwright/test';
import { firstText, type Block, type Note } from '../../lib/carry/contract.ts';
import { canonical } from '../../lib/carry/document.ts';
import { Devices } from './devices.ts';
import { RecoveryRelay, origin } from './relay.ts';
import { call } from './stages.ts';

const devices=new Devices();
await devices.check();
assert((await devices.checkApple(['iPhone','iPad']))>=15,'Use the file reader handoff build.');
const browser=await chromium.launch();
const relay=new RecoveryRelay(devices.directory);
const web=await browser.newPage({baseURL:origin});
const button=(name:string)=>web.getByRole('button',{name,exact:true});
const field=(name:string)=>web.getByLabel(name,{exact:true});
const body='The first reading was clear. A heron arrived.';
const build=process.argv[2]?resolve(process.argv[2]):undefined;
const snapshots:Note[]=[];
const originals=new Map<string,Buffer>();
async function original(file:string,revision:string,space:string,owner:string) {
  const item=(await call(web,{action:'readSource',owner,space,file,revision,include:'original'})).sourceFile!;
  assert.equal(item.meta.revision,revision);
  assert(Buffer.from(item.data!,'base64').equals(originals.get(file+'@'+revision)!),'Changed or missing original');
  return item;
}
async function read() {
  assert.deepEqual(relay.errors,[]);
  const state=(await call(web,{action:'read'})).data!;
  assert.equal(state.reviews.length,0);
  assert.equal(state.notes.length,1);
  return state;
}

async function compare(revision:number,author:string,expected:Block[]) {
  const account=await read();
  const n=account.notes[0];
  assert.equal(n.id,snapshots[0].id);
  assert.equal(n.revision,revision);
  assert.equal(n.updatedBy,author);
  assert(canonical(n.pages)===canonical(snapshots[0].pages),'A page changed during a section edit.');
  assert.equal(n.blocks.length,expected.length);
  for (const [i,block] of expected.entries()) assert.deepEqual(n.blocks[i],block,'Mismatch at section '+(i+1)+' in revision '+revision);
  const retained=n.blocks.filter(linkedFile);
  assert.equal(retained.length,2);
  for(const ref of retained) {
    const source=await original(ref.file,ref.revision,n.space,account.owner);
    assert.equal(source.meta.digest,ref.digest);
  }
  assert.equal(firstText(n),body);
  const question=n.blocks.find(b=>b.kind==='annotation')!;
  const target=n.blocks.find(b=>b.id===question.block)!;
  assert.equal(String(target.text).slice(Number(question.start),Number(question.end)),question.excerpt);
  assert.equal(question.revision,3);
  assert(!question.detached);
  if(revision>=4) {
    const filing=account.spaces.find(s=>s.id===n.space)?.organization?.items[n.id];
    assert.equal(filing?.pinned,true);
    assert.deepEqual(filing.tags,['rivers','counts']);
  }
  snapshots.push(n);
  console.log('Revision',revision,author,'matching blocks, source range and original drawings');
}
try {
  await relay.start(build);
  await web.goto('/signup');
  await field('Username').fill(devices.user.handle);
  await field('Passphrase').fill(devices.user.password);
  await button('Create account').click();
  await button('Open workspace').click();
  await web.getByRole('button',{name:/Sync status/}).waitFor();
  await devices.apple('iPhone','testCreateOnPhone');
  await devices.apple('iPad','testHostedTabletAddsPages');
  const state=await read(),base=state.notes[0];
  assert.equal(base.revision,2);
  assert.equal(firstText(base),body);
  assert.deepEqual(base.pages!.map(p=>p.paper),['ruled','grid']);
  snapshots.push(base);

  const files=await fieldFiles();
  const upload=async (name:string,bytes:Buffer,file:string=id(),previous?:string)=>{
    const stored=(await call(web,{action:'importSource',owner:state.owner,space:base.space,file,operation:id(),
      name,bytes:bytes.length,data:bytes.toString('base64'),previous})).receipt!;
    assert.equal(stored.file,file);
    originals.set(file+'@'+stored.fileRevision,bytes);
    return (await original(file,stored.fileRevision!,base.space,state.owner)).meta;
  };
  const csv=await upload('readings.csv',files['results.csv']);
  const photo=await upload('bank.png',files['bank.png']);
  // The opaque legacy reference and the two file-backed attachments
  // exercise different compatibility paths.
  const target=id();
  const initial:Block[]=[
    {...base.blocks[0],marks:[{style:'italic',start:4,end:9,id:id()}]},
    {id:target,kind:'text',text:'Counted 40 responses at noon.',style:'paragraph'},
    {id:id(),kind:'list',ordered:false,items:['East bank','West bank']},
    {id:id(),kind:'table',rows:[['Day','Total'],['Monday','40']]},
    {id:id(),kind:'link',url:'https://example.org/field',text:'Field guide'},
    {id:id(),kind:'attachment',name:'Legacy.txt',file:id(),bytes:12},
    {id:id(),kind:'annotation',block:target,style:'question',author:'Field tutor',text:'Was that everyone?',
      start:8,end:20,excerpt:'40 responses',revision:3},
    {id:id(),kind:'sticker',page:base.pages![0].id,x:96,y:104,width:290,height:80,text:'North bank'},
    {id:id(),kind:'tag',text:'water'},
    fileBlock(csv,id()),
    fileBlock(photo,id(),base.pages![1].id),
    {id:id(),kind:'survey.unknown',title:'Weather',payload:{observations:[true,null,0.25,['wind','Ω']]}},
  ];
  await call(web,{action:'save',owner:state.owner,operation:id(),space:base.space,note:base.id,base:2,
    title:base.title,block:base.blocks[0].id,text:body,blocks:initial,commands:['insert','format','annotate']});
  await compare(3,'Web',initial);
  await devices.apple('iPhone','testEditMixedParagraph');
  const phone=initial.map((b,i)=>i===1?{...b,text:String(b.text)+' West.'}:b);
  await compare(4,'iPhone',phone);
  await devices.apple('iPhone','testEditMixedTable');
  const tableEdit=phone.map((b,i)=>i===2?{...b,items:['East bank at noon','West bank']}:
    i===3?{...b,rows:[['Day','Total'],['Monday','47']]}:b);
  await compare(5,'iPhone',tableEdit);
  await devices.apple('iPad','testMixedTabletChecksAndMoves');
  const tablet=[...tableEdit];
  [tablet[1],tablet[2]]=[tablet[2],tablet[1]];
  await compare(6,'iPad',tablet);
  const revised=await upload('updated.csv',Buffer.from(files['results.csv'].toString().replace(',40,',',38,')),csv.file,'1');
  assert.equal(revised.revision,'2');
  await relay.restart(build);
  await web.goto('/app/'+base.id);
  await button('Document tools').click();
  await expect(field('List item 1')).toHaveValue('East bank at noon');
  await expect(field('Row 2, column 2')).toHaveValue('47');
  await field('Row 2, column 2').fill('49');
  await button('Save to workspace').click();
  await expect(web.getByText('Saved revision 7',{exact:true})).toBeVisible();
  const webEdit=tablet.map((b,i)=>i===3?{...b,rows:[['Day','Total'],['Monday','49']]}:b);
  await compare(7,'Web',webEdit);
  await web.screenshot({path:join(devices.directory,'mixed.png'),fullPage:true});
  await button('Revision history').click();
  await web.getByText(/Revision 3 · Web/).last().click();
  await button('Restore full revision 3 as a new revision').click();
  await expect(web.getByText('Saved revision 8',{exact:true})).toBeVisible();
  await compare(8,'Web',initial);
  assert.equal(snapshots.at(-1)?.fromRevision,3);
  await devices.apple('iPhone','testRestoredMixedDocument');
  await devices.apple('iPad','testRestoredMixedDocument');
  const revisions=await original(csv.file,'1',base.space,state.owner);
  assert.deepEqual(revisions.versions.map(s=>s.revision),['2','1']);
  await original(csv.file,'2',base.space,state.owner);
  const history=(await call(web,{action:'history',note:base.id})).history!;
  assert.equal(history.length,8);
  if (!await button('Open revision 1').first().isVisible()) await button('Document tools').click();
  await button('Open revision 1').first().click();
  const saving=web.waitForEvent('download');
  await button('Download original').click();
  const download=await saving;
  assert.equal(download.suggestedFilename(),'readings.csv');
  assert(readFileSync(await download.path()).equals(files['results.csv']));
  await download.delete();
  assert(canonical(history.slice(0,7).reverse())===canonical(snapshots),'History differs from captured versions.');
  assert.deepEqual(relay.errors,[]);
  writeFileSync(join(devices.directory,'mixed-history.json'),JSON.stringify(history),{mode:0o600});
  console.log('Eight revisions verified across both Apple clients and the browser, including full restore after restart.');
} finally {
  await browser.close();
  await relay.close();
}
