// Isolated discovery of the same decision from both Apple clients and the browser and a cold
// offline cancellation. Use the dedicated recovery devices and local service.
import { strict as assert } from 'node:assert';
import { randomUUID as id } from 'node:crypto';
import { chromium, expect } from '@playwright/test';
import { resolve } from 'node:path';
import { Devices } from './devices.ts';
import { RecoveryRelay, origin } from './relay.ts';
import { call } from './stages.ts';
import { firstText } from '../../lib/carry/contract.ts';

const devices=new Devices();
await devices.check();
assert((await devices.checkApple(['iPhone','iPad']))>=14,'Build the Handoff target with decisions.');
const browser=await chromium.launch();
const relay=new RecoveryRelay(devices.directory);
const web=await browser.newPage({baseURL:origin});
const button=(name:string)=>web.getByRole('button',{name,exact:true});
const field=(name:string)=>web.getByLabel(name,{exact:true});
const original='The first reading was clear.';
const updated=original+' A heron arrived.';
const read=async()=> (await call(web,{action:'read'})).data!;
async function decision(key:string) {
  const data=await read();
  assert.equal(data.notes.length,1);
  assert.equal(data.notes[0].revision,1);
  assert.equal(firstText(data.notes[0]),original);
  assert.equal(data.reviews.length,0);
  assert.deepEqual(relay.errors,[]);
  return data.library!.decisions!.find(d=>d.id===key)!;
}
try {
  await relay.start(process.argv[2]?resolve(process.argv[2]):undefined);
  await web.goto('/signup');
  await field('Username').fill(devices.user.handle);
  await field('Passphrase').fill(devices.user.password);
  await button('Create account').click();
  await button('Open workspace').click();
  await web.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await field('Note title').fill('Riverside notes');
  await field('Note text').fill(original);
  await button('Save to workspace').click();
  await expect(web.getByText('Saved revision 1',{exact:true})).toBeVisible();
  const {owner,notes:[n]}=await read(),ref={note:n.id,revision:n.revision};
  const prepare=async(summary:string,effect:object)=>(await call(web,{action:'decision',owner,space:n.space,
    operation:id(),command:{kind:'prepare',proposal:{summary,source:ref,effect}}})).receipt!.decision!;
  const key=await prepare('Recheck the water reading',{kind:'warning',target:ref,detail:'Compare the measurement time.'});
  await devices.apple('iPhone','testOpenEvidenceWarning');
  const first=await decision(key);
  assert.equal(first.state,'open');
  assert.equal(first.notice,'archived');
  await web.reload();
  await button('Review 1').click();
  await web.getByRole('dialog').getByRole('button',{name:/Recheck the water reading/}).click();
  await button('Acknowledge warning').click();
  await expect(web.getByRole('dialog').getByRole('status')).toContainText('Completed');
  await button('Close').click();
  await devices.apple('iPhone','testWarningReceipt');
  const warning=await decision(key);
  assert.equal(warning.state,'completed');
  assert.equal(warning.history.filter(e=>e.state==='completed').length,1);
  assert.equal((await read()).library!.activity.filter(e=>e.decision===key&&e.label.startsWith('Acknowledged')).length,1);
  console.log('The archived iPhone alert reopened the one confirmed web result.');
  const edit=await prepare('Describe the bank',{kind:'edit',target:ref,block:n.blocks[0].id,text:updated});
  await devices.apple('iPad','testApproveParagraph');
  assert.equal((await decision(edit)).state,'approved');
  await devices.apple('iPhone','testSeeApprovedParagraph');
  relay.faults.set('iPhone','offline');
  await devices.apple('iPhone','testWithdrawWhenDisconnected');
  assert.equal((await decision(edit)).state,'approved');
  relay.faults.delete('iPhone');
  await devices.apple('iPhone','testWithdrawalReceipt');
  const outcome=await decision(edit);
  assert.equal(outcome.state,'withdrawn');
  assert.deepEqual(outcome.history.map(e=>[e.by,e.state]),[['Web','open'],['iPad','approved'],['iPhone','withdrawn']]);
  await devices.apple('iPad','testWithdrawalReceipt');
  await web.reload();
  await button('Alerts').click();
  await button('Results 2').click();
  await web.getByRole('dialog').getByRole('button',{name:/Describe the bank/}).click();
  await expect(web.getByText('Withdrawn · Proposal 1',{exact:true})).toBeVisible();
  assert.equal((await decision(edit)).state,'withdrawn');
  console.log('A cold iPhone withdrawal reached the approved change exactly once and all clients retained revision 1.');
} finally {
  await browser.close();
  await relay.close();
}
