// Uses disposable Apple simulators.
// No hosted account, connector, staging credentials or fault routes are involved.
import { chromium } from '@playwright/test';
import { strict as assert } from 'node:assert';
import { Devices } from './devices.ts';
import { RecoveryRelay, origin } from './relay.ts';
import * as check from './stages.ts';

const devices=new Devices();
await devices.check();
const browser=await chromium.launch();
const relay=new RecoveryRelay(devices.directory);
try {
  await relay.start();
  const page=await browser.newPage({baseURL:origin});
  const lab={page,relay};
  await page.goto('/signup');
  await page.getByLabel('Username').fill(devices.user.handle);
  await page.getByLabel('Passphrase',{exact:true}).fill(devices.user.password);
  await page.getByRole('button',{name:'Create account',exact:true}).click();
  await page.getByRole('button',{name:'Open workspace',exact:true}).click();
  await page.getByRole('button',{name:/Sync status/}).waitFor();

  await devices.apple('iPhone','testCreateOnPhone');
  await check.created(lab);
  relay.faults.set('iPhone','offline');
  await devices.apple('iPhone','testOfflinePhone');
  await check.offline(lab);
  relay.faults.delete('iPhone');
  await devices.apple('iPhone','testRecoveredPhone');
  await check.recovered(lab);

  relay.faults.set('iPad','drop');
  await devices.apple('iPad','testQueueInk');
  await check.oneStroke(lab);
  relay.faults.set('iPad','drop');
  await devices.apple('iPad','testRelaunchWaitingForInk');
  await check.oneStroke(lab);
  assert.equal(relay.faults.get('iPad'),'offline');
  relay.faults.delete('iPad');
  await devices.apple('iPad','testSaveRemainingInk');
  await check.twoStrokes(lab);
  await check.restart(lab);

  relay.faults.set('iPhone','before');
  await devices.apple('iPhone','testOfflineConflict');
  relay.faults.set('iPad','before');
  await devices.apple('iPad','testQueueTabletText');
  await check.beforeTabletText(lab);
  relay.faults.delete('iPad');
  await devices.apple('iPad','testRecoverSubmittedText');
  await check.firstTabletText(lab);
  await devices.apple('iPad','testDeliverRemainingText');
  await check.lastTabletText(lab);

  relay.faults.delete('iPhone');
  await devices.apple('iPhone','testReviewRecoveredConflict');
  await check.complete(lab);
  await devices.apple('iPad','testReopenRecoveredNote');
  await devices.apple('iPhone','testReopenRecoveredNote');
  await check.complete(lab,true);
  console.log('Both Apple clients and the browser reopened the resolution. One accepted revision per contribution.');
} finally {
  await browser.close();
  await relay.close();
}
