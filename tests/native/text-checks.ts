// All traffic stays on loopback. Use the same clean, disposable devices as
// the recovery suite. The two hosted identity checks are separate evidence.
import { strict as assert } from 'node:assert';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium, expect } from '@playwright/test';
import { Database } from '../../lib/carry/database.ts';
import { runLedger, type Ledger } from '../../scripts/worker-ledger.ts';
import { simulatedCounter } from '../../scripts/count-process.ts';
import { dispatchCount } from '../../scripts/dispatch-count.ts';
import { Devices } from './devices.ts';
import { coordinate } from './simulator.ts';
import { RecoveryRelay, origin } from './relay.ts';
import { call } from './stages.ts';

const devices=new Devices();
await devices.check();
const browser=await chromium.launch();
const relay=new RecoveryRelay(devices.directory);
const db=new Database(join(devices.directory,'accounts.sqlite'));
try {
  await relay.start();
  const page=await browser.newPage({baseURL:origin});
  await page.goto('/signup');
  await page.getByLabel('Username').fill(devices.user.handle);
  await page.getByLabel('Passphrase',{exact:true}).fill(devices.user.password);
  await page.getByRole('button',{name:'Create account',exact:true}).click();
  await page.getByRole('button',{name:'Open workspace',exact:true}).click();
  await page.getByRole('button',{name:/Sync status/}).waitFor();
  const read=async()=>(await call(page,{action:'read'})).data!;
  const start=await read();
  const {owner}=start;
  assert.equal(start.notes.length,0);
  const ledger:Ledger=async command=>runLedger(db,command);
  const limits={slots:1,perWorkerCents:1,totalCents:1,until:Date.now()+15*60000};
  await ledger({action:'grant',owner,mode:'simulation',expires:limits.until});
  await devices.apple('iPhone','testCreateOnPhone');
  const created=await read();
  assert.equal(created.notes.length,1);
  const note=created.notes[0];
  assert.equal(note.revision,1);
  await devices.apple('iPhone','testRequestCount');
  const first=(await read()).worker.jobs!;
  assert.equal(first.length,1);
  assert.equal(first[0].state,'waiting');
  // Make a real snapshot older than the next cancellation. The server has
  // already read the new space when its reply is held at the relay.
  const pad=await coordinate(devices,'iPad','testCancelAndRequestCount');
  const letCancel=await pad.signal('observing');
  const space=randomUUID();
  await call(page,{action:'space',owner,operation:randomUUID(),space,title:'Other fieldwork'});
  let release!:()=>void;
  const gate=new Promise<void>(resolve=>{ release=resolve; });
  let held=false;
  relay.beforeReadReply=async (label,reply)=>{
    if (label!=='iPad' || held || !reply.data?.spaces.some(item=>item.id===space)) return;
    assert.equal(reply.data.worker.jobs?.[0]?.state,'waiting');
    held=true;
    letCancel();
    await gate;
  };
  try {
    const letContinue=await pad.signal('cancelled');
    assert(held,'The iPad never refreshed while waiting for its count');
    assert.equal((await read()).worker.jobs?.[0]?.state,'cancelled');
    release();
    letContinue();
    await pad.finish();
  } finally {
    release();
    relay.beforeReadReply=undefined;
  }
  const second=(await read()).worker.jobs!;
  assert.deepEqual(second.map(j=>j.state),['waiting','cancelled']);
  assert.equal(second[1].operation,first[0].operation);
  assert.notEqual(second[0].operation,first[0].operation);

  const serve=async()=>{
    for(let attempt=0;attempt<240;attempt++) {
      const jobs=(await read()).worker.jobs!;
      if(jobs.length===3) {
        assert.deepEqual(jobs.map(j=>j.state),['waiting','cancelled','cancelled']);
        assert.equal(jobs[1].operation,second[0].operation);
        assert(jobs.every(j=>j.note===note.id && j.revision===1 && j.check==='simulation'));
        const worker=simulatedCounter(devices.directory);
        assert.equal(await dispatchCount(ledger,owner,limits,worker),'done');
        assert.equal(await dispatchCount(ledger,owner,limits,worker),'idle');
        return;
      }
      await delay(250);
    }
    throw new Error('iPhone did not submit a fresh count.');
  };
  const checks=await Promise.allSettled([devices.apple('iPhone','testRequestAndObserveCount'),serve()]);
  for(const check of checks) if(check.status==='rejected') throw check.reason;
  await relay.restart();
  const after=await read();
  assert.deepEqual(after.notes,created.notes);
  const jobs=after.worker.jobs!;
  assert.deepEqual(jobs.map(j=>j.state),['done','cancelled','cancelled']);
  assert.deepEqual(jobs[0].result,{words:5,characters:28});
  const owners=[];
  for(const job of jobs) {
    const receipt=(await call(page,{action:'receipt',operation:job.operation})).receipt!;
    assert.equal(receipt.operation,job.operation);
    assert.equal(receipt.action,'countText');
    owners.push(after.devices.find(d=>d.id===receipt.device)?.label);
  }
  assert.deepEqual(owners,['iPhone','iPad','iPhone']);
  await page.goto('/app/'+note.id);
  await page.getByRole('button',{name:/Account & devices/}).click();
  await expect(page.getByText('5 words · 28 characters',{exact:true})).toBeVisible();
  await expect(page.getByText('Revision 1 · Cancelled',{exact:true})).toHaveCount(2);
  await devices.apple('iPhone','testReadCount');
  await devices.apple('iPad','testReadCount');
  assert.deepEqual(relay.counts,[
    {device:'iPhone',action:'countText',status:200},
    {device:'iPad',action:'cancelCount',status:200},
    {device:'iPad',action:'countText',status:200},
    {device:'iPhone',action:'cancelCount',status:200},
    {device:'iPhone',action:'countText',status:200},
  ]);
  assert.deepEqual(relay.errors,[]);
  console.log('Both Apple clients and the browser read one simulated result. Both cancellations and the original note survived restart.');
} catch (error) {
  console.error('Count requests',relay.counts,'Relay errors',relay.errors);
  throw error;
} finally {
  db.close();
  await browser.close();
  await relay.close();
}
