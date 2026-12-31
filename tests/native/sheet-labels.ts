// Exercise the real editors and native stores. Only the tablet's network
// response is interrupted, using the dedicated loopback relay.
import { strict as assert } from 'node:assert';
import { resolve } from 'node:path';
import { chromium, expect } from '@playwright/test';
import { firstText, type Note } from '../../lib/carry/contract.ts';
import { Devices } from './devices.ts';
import { RecoveryRelay, origin } from './relay.ts';
import { call } from './stages.ts';

const devices=new Devices();
await devices.check();
const relay=new RecoveryRelay(devices.directory);
const build=process.argv[2]?resolve(process.argv[2]):undefined;
const browser=await chromium.launch();
const web=await browser.newPage({baseURL:origin});
const first='The first reading was clear.';
const second=first+' A heron arrived.';
const third=second+' Recorded by the bridge.';
const final=third+' Rain began at noon.';
const authors=['iPhone','iPad','Web','iPhone','iPad','iPad','iPad','iPhone','iPhone'];
const versions:Note[]=[];

async function inspect(revision:number) {
  assert.deepEqual(relay.errors,[]);
  const account=(await call(web,{action:'read'})).data!;
  assert.equal(account.notes.length,1);
  assert.equal(account.reviews.length,0);
  const note=account.notes[0];
  assert.equal(note.revision,revision);
  assert.equal(note.updatedBy,authors[revision-1]);
  assert.equal(note.title,'Riverside notes');
  assert.equal(firstText(note),[first,second,third][revision-1]??final);
  if(versions.length) assert.equal(note.id,versions[0].id);
  const history=(await call(web,{action:'history',note:note.id})).history!;
  assert.deepEqual(history.slice().reverse(),[...versions,note],'An earlier revision changed or a save was duplicated.');
  const sheets=note.pages??[];
  assert.equal(sheets.length,revision===1?0:2);
  if(revision===2) assert.deepEqual(sheets.map(p=>p.paper),['ruled','grid']);
  if(revision===3 || revision===4) assert.deepEqual(sheets,versions[1].pages,'Text edit changed ink.');
  if(revision===5) {
    const [pen,grid]=versions[1].pages!;
    assert.equal(sheets[0].id,pen.id);
    assert(sheets[0].drawing!==pen.drawing && sheets[0].preview!==pen.preview);
    assert.deepEqual(sheets[1],grid,'The lasso affected another page.');
  }
  const removed=revision===7||revision===8;
  if(revision>=6) {
    assert.equal(note.blocks.length,3);
    for(const [index,source] of versions[4].pages!.entries()) {
      const sheet=sheets.find(p=>p.id===source.id)!;
      assert(sheet && sheet.drawing===source.drawing && sheet.preview===source.preview);
      assert.equal(sheet.paper,source.paper);
      assert.equal(sheet.removed,index===0 && removed);
      const label=note.blocks.find(b=>b.kind==='sticker' && b.page===source.id)!;
      assert.equal(label.text,index===0?'North bank':revision<8?'South bank':'South bank 40');
      if(revision>6) {
        const original=versions[5].blocks.find(b=>b.page===source.id)!;
        assert.deepEqual(label,{...original,text:label.text});
      }
    }
    if(revision===8) assert.deepEqual(sheets,versions[6].pages,'Phone changed the sheet while editing its label.');
  }
  await web.goto('/app/'+note.id);
  await expect(web.getByLabel('Note text')).toHaveValue(firstText(note));
  await expect(web.getByText('Saved revision '+revision,{exact:true})).toBeVisible();
  for(const [i,p] of sheets.filter(p=>!p.removed).entries()) {
    if(i) await web.getByRole('button',{name:'Next sheet'}).click();
    const img=web.locator('.personal-editor .ink-sheet img');
    await img.scrollIntoViewIfNeeded();
    await expect(img).toHaveJSProperty('naturalWidth',1152);
    assert(await img.getAttribute('src')==='data:image/png;base64,'+p.preview);
  }
  if(revision>=6) {
    await expect(web.getByText('On paper · North bank',{exact:true})).toHaveCount(removed?0:1);
    await expect(web.getByText('On paper · South bank'+(revision>=8?' 40':''),{exact:true})).toHaveCount(1);
    if(removed) await expect(web.getByRole('button',{name:'Next sheet'})).toHaveCount(0);
  }
  versions.push(note);
  console.log('Verified sheet data and browser view for revision',revision);
}

try {
  await relay.start(build);
  await web.goto('/signup');
  await web.getByLabel('Username').fill(devices.user.handle);
  await web.getByLabel('Passphrase',{exact:true}).fill(devices.user.password);
  await web.getByRole('button',{name:'Create account',exact:true}).click();
  await web.getByRole('button',{name:'Open workspace',exact:true}).click();
  await web.getByRole('button',{name:/Sync status/}).waitFor();

  await devices.apple('iPhone','testCreateOnPhone');
  await inspect(1);
  await devices.apple('iPad','testHostedTabletAddsPages');
  await inspect(2);
  await web.getByLabel('Note text').fill(third);
  await web.getByRole('button',{name:'Save to workspace',exact:true}).click();
  await expect(web.getByText('Saved revision 3',{exact:true})).toBeVisible();
  await inspect(3);
  await devices.apple('iPhone','testFinishOnPhone');
  await inspect(4);
  await devices.apple('iPad','testHostedMoveOriginalStroke');
  await inspect(5);
  await devices.apple('iPad','testHostedLabelBothSheets');
  await inspect(6);

  relay.faults.set('iPad','drop');
  await devices.apple('iPad','testQueueSheetRemoval');
  const dropped=relay.saves.find(v=>v.label==='iPad' && v.fault==='drop')!;
  assert.equal(dropped.receipt?.revision,7);
  assert.equal(dropped.receipt.operation,dropped.write.operation);
  assert.equal(relay.faults.get('iPad'),'offline');
  await inspect(7);
  await relay.restart(build);
  relay.faults.delete('iPad');
  await devices.apple('iPad','testRecoverSheetRemoval');
  const replay=relay.saves.find(v=>v.label==='iPad' && v.write.base===6 && !v.fault)!;
  assert.deepEqual(replay.write,dropped.write);
  assert.deepEqual(replay.receipt,dropped.receipt);
  await devices.apple('iPhone','testEditVisibleLabel');
  await inspect(8);
  await devices.apple('iPhone','testHostedRestoreFirstSheet');
  await inspect(9);
  await relay.restart(build);
  await devices.apple('iPad','testHostedReadRestoredSheets');
  assert.deepEqual(relay.errors,[]);
  assert.deepEqual((await call(web,{action:'history',note:versions[0].id})).history,versions.slice().reverse());
  console.log('One removal receipt after retry. All nine versions and both labeled sheets survived two service restarts.');
} finally {
  await browser.close();
  await relay.close();
}
