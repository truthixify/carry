// Two real PencilKit canvases on disposable simulators. The relay only controls connectivity.
import { strict as assert } from 'node:assert';
import { chromium, expect } from '@playwright/test';
import { firstText, type InkPage, type Note } from '../../lib/carry/contract.ts';
import { Devices } from './devices.ts';
import { RecoveryRelay, origin } from './relay.ts';
import { call, preview } from './stages.ts';

const devices=new Devices();
await devices.checkApple(['iPhone','iPad']);
const browser=await chromium.launch();
const relay=new RecoveryRelay(devices.directory);
const web=await browser.newPage({baseURL:origin});
const paragraph='The first reading was clear. A heron arrived.';

async function snapshot() {
  assert.deepEqual(relay.errors,[]);
  return (await call(web,{action:'read'})).data!;
}

async function original(revision:number) {
  const data=await snapshot();
  assert.equal(data.notes.length,1);
  assert.equal(data.reviews.length,0);
  const note=data.notes[0];
  assert.equal(note.revision,revision);
  assert.equal(firstText(note),paragraph);
  assert.deepEqual(note.pages?.map(p=>p.paper),['ruled','grid']);
  return note;
}

function changed(previous:InkPage,current:InkPage) {
  assert.equal(current.id,previous.id);
  assert.equal(current.paper,previous.paper);
  assert(current.drawing && current.drawing!==previous.drawing);
  assert(current.preview && current.preview!==previous.preview);
  assert.notEqual(current.stamp,previous.stamp);
}

function copied(source:InkPage,copy:InkPage) {
  assert.notEqual(copy.id,source.id);
  assert.notEqual(copy.stamp,source.stamp);
  assert.deepEqual(copy,{...source,id:copy.id,stamp:copy.stamp});
}

async function inspect(note:Note) {
  assert.equal(firstText(note),paragraph);
  const history=(await call(web,{action:'history',note:note.id})).history!;
  assert.equal(history.length,note.revision);
  assert.deepEqual(history[0],note);
  await web.goto('/app/'+note.id);
  await expect(web.getByLabel('Note text')).toHaveValue(paragraph);
  await preview(web,note);
  await web.getByRole('button',{name:'Next sheet'}).click();
  const img=web.locator('.personal-editor .ink-sheet img');
  await expect(img).toHaveJSProperty('naturalWidth',1152);
  assert((await img.getAttribute('src'))==='data:image/png;base64,'+note.pages![1].preview);
}

try {
  await relay.start();
  await web.goto('/signup');
  await web.getByLabel('Username').fill(devices.user.handle);
  await web.getByLabel('Passphrase',{exact:true}).fill(devices.user.password);
  await web.getByRole('button',{name:'Create account',exact:true}).click();
  await web.getByRole('button',{name:'Open workspace',exact:true}).click();
  await web.getByRole('button',{name:/Sync status/}).waitFor();

  await devices.apple('iPhone','testCreateOnPhone');
  await devices.apple('iPad','testHostedTabletAddsPages');
  const base=await original(2);
  await devices.apple('iPhone','testReadTwoSheetsBeforeOutage');
  relay.faults.set('iPhone','offline');
  await devices.apple('iPhone','testQueueSecondSheet');
  const other=relay.saves.at(-1)!;
  assert(other.label==='iPhone' && other.fault==='offline' && !other.receipt);
  assert.equal(other.write.base,2);
  assert.equal(other.write.pages?.length,1);
  changed(base.pages![1],other.write.pages![0]);
  assert.deepEqual(await original(2),base);
  await devices.apple('iPad','testEditFirstSheet');
  const tablet=await original(3);
  changed(base.pages![0],tablet.pages![0]);
  assert.deepEqual(base.pages![1],tablet.pages![1]);

  relay.faults.delete('iPhone');
  await devices.apple('iPhone','testReopenMergedPages');
  const merged=await original(4);
  assert.deepEqual(merged.pages,[tablet.pages![0],other.write.pages![0]]);
  assert.deepEqual(relay.saves.at(-1)?.write,other.write);
  assert.equal(relay.saves.at(-1)?.receipt?.revision,4);
  await inspect(merged);
  console.log('Independent offline changes to different pages merged at revision 4.');

  relay.faults.set('iPhone','offline');
  await devices.apple('iPhone','testQueueCompetingPage');
  const competing=relay.saves.at(-1)!;
  assert(competing.label==='iPhone' && competing.fault==='offline' && !competing.receipt);
  assert.equal(competing.write.base,4);
  assert.equal(competing.write.pages?.length,1);
  changed(merged.pages![0],competing.write.pages![0]);
  await devices.apple('iPad','testCompeteWithPhone');
  const kept=await original(5);
  changed(merged.pages![0],kept.pages![0]);
  assert.deepEqual(kept.pages![1],merged.pages![1]);
  assert(kept.pages![0].drawing!==competing.write.pages![0].drawing);
  relay.faults.delete('iPhone');
  await devices.apple('iPhone','testKeepOtherDrawingAsCopy');
  assert.deepEqual(relay.saves.at(-1)?.write,competing.write);
  assert.equal(relay.resolutions.length,1);
  const {input,receipt}=relay.resolutions[0];
  assert.equal(input.choice,'copy');
  assert.equal(input.review,relay.saves.at(-1)?.receipt?.review);
  assert.equal(receipt.revision,1);
  assert.equal(receipt.operation,input.operation);
  assert.equal(receipt.note,input.copy);
  assert.notEqual(receipt.note,kept.id);
  await relay.restart();
  for (let replay=0;replay<2;replay++) assert.deepEqual((await call(web,input)).receipt,receipt);
  const split=await snapshot();
  assert.equal(split.notes.length,2);
  assert.equal(split.reviews.length,0);
  assert.deepEqual(split.notes.find(n=>n.id===base.id),kept);
  const copy=split.notes.find(n=>n.id===receipt.note)!;
  assert.equal(copy.revision,1);
  copied(competing.write.pages![0],copy.pages![0]);
  copied(kept.pages![1],copy.pages![1]);
  await inspect(kept);
  await inspect(copy);
  console.log('Both same-page drawings survived. Replaying the copy twice after restart returned one receipt.');

  await devices.apple('iPhone','testEditDrawingCopy');
  await devices.apple('iPad','testEditOriginalAfterCopy');
  await relay.restart();
  await devices.apple('iPhone','testReopenIndependentCopy');
  await devices.apple('iPad','testReopenIndependentOriginal');
  const end=await snapshot();
  assert.equal(end.notes.length,2);
  assert.equal(end.reviews.length,0);
  const later=end.notes.find(n=>n.id===base.id)!;
  const alternate=end.notes.find(n=>n.id===copy.id)!;
  assert.equal(later.revision,6);
  assert.equal(alternate.revision,2);
  assert.deepEqual(later.pages![0],kept.pages![0]);
  changed(kept.pages![1],later.pages![1]);
  changed(copy.pages![0],alternate.pages![0]);
  assert.deepEqual(alternate.pages![1],copy.pages![1]);
  await inspect(later);
  await inspect(alternate);
  console.log('Independent sheets reopened with native editing and matching portable previews.');
} finally {
  await browser.close();
  await relay.close();
}
