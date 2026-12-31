// A brief can be prepared when all clients are closed. This cross-client
// run uses a local simulator worker. The private Sprite run is separate.
import { strict as assert } from 'node:assert';
import { join,resolve } from 'node:path';
import { chromium,expect } from '@playwright/test';
import { Database } from '../../lib/carry/database.ts';
import { state } from '../evidence-journey.ts';
import { click,panel } from '../sharing-journey.ts';
import { preparation,ready } from '../preparation-journey.ts';
import { Devices } from './devices.ts';
import { RecoveryRelay,origin } from './relay.ts';

const devices=new Devices();
await devices.check();
assert((await devices.checkApple(['iPhone','iPad']))>=18);
const relay=new RecoveryRelay(devices.directory);
const browser=await chromium.launch();
const context=await browser.newContext({baseURL:origin});
const db=new Database(join(devices.directory,'accounts.sqlite'));
const build=process.argv[2]?resolve(process.argv[2]):undefined;
try {
  await relay.start(build);
  const web=await context.newPage();
  const {dispatch,owner,file}=await preparation(web,db,devices.directory,devices.user);
  await web.reload();
  await click(web,'Work sessions');
  await click(web,'Enable scheduling');
  await expect(panel(web)).toContainText('Scheduling on');
  await web.close();
  await devices.apple('iPhone','testRequestSession');
  const left=db.one<{id:string;state:string}>('SELECT id,state FROM preparations WHERE owner=?',owner);
  assert.equal(left?.state,'waiting');
  await relay.restart(build);
  assert.equal(await dispatch(),'review');
  assert.equal(await dispatch(),'idle');
  await devices.apple('iPad','testReviewSession');
  await relay.restart(build);
  await devices.apple('iPhone','testReadKeptSession');
  await devices.apple('iPhone','testScheduleBrief');
  await relay.restart(build);
  const again=await context.newPage();
  await again.goto('/app');
  const all=await state(again);
  const jobs=all.library!.schedule!.jobs;
  assert.deepEqual(jobs.map(j=>j.state),['cancelled','review']);
  const j=jobs[1];
  assert.equal(j.id,left?.id);
  assert.equal(j.requestedBy,'iPhone');
  assert.equal(j.plan?.source.file,file);
  assert.equal(j.plan?.deadline,'2037-03-18');
  assert.equal(j.attempts.length,1);
  assert.equal(jobs[0].requestedBy,'iPhone');
  assert.equal(jobs[0].attempts.length,0);
  assert.equal(all.library?.activity.filter(x=>x.label.endsWith('prepared a session for review')).length,1);
  await ready(again);
  assert.equal((await state(again)).library?.schedule?.jobs[1].choice,'keep');
  assert.equal(await dispatch(),'idle');
  assert.deepEqual(relay.errors,[]);
  console.log('Closed-client simulation, exact deadline and review across both Apple clients and the browser and three service restarts passed.');
} finally {
  await browser.close();await relay.close();db.close();
}
