// Follow one warning from capture through deferral, correction and cold reopen.
import { strict as assert } from 'node:assert';
import { resolve } from 'node:path';
import { chromium, expect } from '@playwright/test';
import { evidenceDraft, state, changeSample } from '../evidence-journey.ts';
import { Devices } from './devices.ts';
import { RecoveryRelay, origin } from './relay.ts';

const devices=new Devices();
await devices.check();
assert((await devices.checkApple(['iPhone','iPad']))>=15);
const relay=new RecoveryRelay(devices.directory);
const browser=await chromium.launch();
try {
  const build=process.argv[2]?resolve(process.argv[2]):undefined;
  await relay.start(build);
  const web=await browser.newPage({baseURL:origin});
  const draft=await evidenceDraft(web,devices.user,'Riverside notes');
  await changeSample(web);
  await draft.save();
  const initial=await state(web);
  assert.equal(initial.notes[0].blocks[1].text,'Counted 40 responses at noon.');
  assert.equal(initial.library!.claims![0].atSave,'102');
  await devices.apple('iPhone','testDeferEvidence');
  await relay.restart(build);
  const pending=await state(web);
  assert.equal(pending.notes[0].revision,2);
  assert.deepEqual(pending.library!.decisions!.map(d=>d.state),['deferred']);
  await devices.apple('iPhone','testCorrectEvidence');
  await relay.restart(build);
  await devices.apple('iPad','testReceiveEvidenceFromiPhone');
  await devices.apple('iPhone','testReopenCorrectedEvidence');
  await web.reload();
  await expect(web.getByRole('textbox',{name:'Paragraph 2',exact:true})).toHaveValue('Counted 38 responses at noon.');
  const saved=await state(web);
  assert.equal(saved.notes[0].revision,3);
  assert.equal(saved.library!.claims![0].state,'valid');
  assert.equal(saved.library!.claims![0].source.revision,'102');
  assert.deepEqual(saved.library!.decisions!.map(d=>d.state),['completed']);
  assert.deepEqual(relay.errors,[]);
  console.log('All both Apple clients and the browser matched the corrected citation after two restarts.');
} finally {
  await browser.close();
  await relay.close();
}
