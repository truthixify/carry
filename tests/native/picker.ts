// Real system pickers on dedicated, signed-out test devices. Uses only a generated note.
import {strict as assert} from 'node:assert';
import {randomBytes} from 'node:crypto';
import {resolve} from 'node:path';
import {chromium,expect} from '@playwright/test';
import {state} from '../evidence-journey.ts';
import {click,enter} from '../sharing-journey.ts';
import {send} from '../navigation-journey.ts';
import {Devices} from './devices.ts';
import {RecoveryRelay,origin} from './relay.ts';

const devices=new Devices();
const platform=process.argv[2];
assert(platform==='iPhone'||platform==='iPad');
assert((await devices.checkApple([platform]))>=19);
const relay=new RecoveryRelay(devices.directory);
const browser=await chromium.launch();
const build=process.argv[3]?resolve(process.argv[3]):undefined;
const title='Estuary '+randomBytes(4).toString('hex');
const text='The first reading was clear.';
try {
  await relay.start(build);
  const page=await browser.newPage({baseURL:origin});
  await enter(page,devices.user);
  await page.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await page.getByLabel('Note title',{exact:true}).fill(title);
  await page.getByLabel('Note text',{exact:true}).fill(text);
  await click(page,'Save to workspace');
  await expect(page.getByText('Saved revision 1',{exact:true})).toBeVisible();
  const before=await state(page);
  assert.equal(before.notes.length,1);
  const first=before.notes[0];
  assert.equal(first.title,title);
  await page.goto('about:blank');
  await relay.restart(build);
  await devices.apple(platform,'testRestoreFromFiles');
  await relay.restart(build);
  const after=await state(page);
  assert.equal(after.owner,before.owner);
  assert.equal(after.notes.length,2);
  assert.equal(after.spaces.length,2);
  const project=after.spaces.find(s=>s.title===title);
  assert(project&&project.id!==first.space);
  const restored=after.notes.find(n=>n.space===project.id);
  assert(restored&&restored.id!==first.id);
  assert.equal(restored.updatedBy,platform);
  assert.equal(restored.title,title);
  assert.equal(restored.blocks[0].text,text);
  assert.notEqual(restored.blocks[0].id,first.blocks[0].id);
  assert.deepEqual(after.notes.find(n=>n.id===first.id),first);
  assert.deepEqual((await send(page,{action:'portable',owner:before.owner,command:{kind:'list'}})).portable?.transfers,[]);
  assert.deepEqual(relay.errors,[]);
  console.log(platform,'exported a ZIP, removed the server copy, selected the original in Files and restored after restart.');
} finally {
  await browser.close();
  await relay.close();
}
