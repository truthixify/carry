// Supply a trusted earlier service package and optionally an earlier Apple Handoff build.
import { strict as assert } from 'node:assert';
import { randomUUID, createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join, resolve, relative } from 'node:path';
import { chromium, expect } from '@playwright/test';
import { firstText, version, type Block } from '../../lib/carry/contract.ts';
import { sources } from '../../scripts/service-inputs.ts';
import { Devices } from './devices.ts';
import { RecoveryRelay, origin } from './relay.ts';
import { call, offline } from './stages.ts';

const previous=process.argv[2] && resolve(process.argv[2]);
assert(previous && previous!==process.cwd(),'Supply a separate, trusted earlier build.');
const manifest=JSON.parse(readFileSync(join(previous,'service-manifest.json'),'utf8'));
assert.equal(manifest.schema,version);
function digest(base:string,paths:string[]) {
  const sha=createHash('sha256');
  for (const path of paths) {
    assert.equal(relative(base,resolve(base,path)),path);
    assert(!path.startsWith('..'));
    const bytes=readFileSync(join(base,path));
    sha.update(path).update('\0').update(String(bytes.length)).update('\0').update(bytes);
  }
  return sha.digest('hex');
}
assert.equal(digest(previous,manifest.sources),manifest.sha256);
const current=digest(process.cwd(),sources);
assert.notEqual(current,manifest.sha256);
const buildId=(path:string)=>readFileSync(join(path,'.next','BUILD_ID'),'utf8').trim();
assert.notEqual(buildId(previous),buildId('.'));
const devices=new Devices();
const currentVersion=await devices.checkApple(['iPhone']);
const earlierPhone=process.argv[3] ? new Devices(resolve(process.argv[3]),devices.run) : devices;
let originalVersion=currentVersion;
if(earlierPhone!==devices) {
  originalVersion=await earlierPhone.checkApple(['iPhone']);
  assert(originalVersion<currentVersion,'Supply an older Handoff build.');
  earlierPhone.user=devices.user;
}
const browser=await chromium.launch();
const relay=new RecoveryRelay(devices.directory);
const original='The first reading was clear.';
const updated=original+' A heron arrived.';
const second='The tide turned at four.';
const correction=second+' It was earlier upstream.';
const noteTitle='Riverside notes';

try {
  await relay.start(previous);
  const page=await browser.newPage({baseURL:origin});
  const assets=()=>page.locator('script[src*="/_next/static/"]').evaluateAll(tags=>tags.map(t=>t.getAttribute('src')));
  await page.goto('/signup');
  await page.getByLabel('Username').fill(devices.user.handle);
  await page.getByLabel('Passphrase',{exact:true}).fill(devices.user.password);
  await page.getByRole('button',{name:'Create account',exact:true}).click();
  await page.getByRole('button',{name:'Open workspace',exact:true}).click();
  await page.getByRole('button',{name:/Sync status/}).waitFor();
  await earlierPhone.apple('iPhone','testCreateOnPhone');
  relay.faults.set('iPhone','offline');
  await earlierPhone.apple('iPhone','testOfflinePhone');
  await offline({relay,page});
  await earlierPhone.verifyInstalledPhone();
  const {owner,notes,devices:enrolled}= (await call(page,{action:'read'})).data!;
  const phone=enrolled.filter(d=>d.label==='iPhone');
  assert.equal(phone.length,1);
  assert.equal(enrolled.length,2);
  const base=notes[0];
  const text=base.blocks[0];
  const old=await assets();
  assert(old.length>0);
  await relay.restart();
  await page.reload();
  await expect(page.getByLabel('Note text')).toHaveValue(original);
  const fresh=await assets();
  assert(fresh.length>0 && fresh.some(s=>!old.includes(s)),'The browser did not load the updated application.');
  assert.equal((await call(page,{action:'read'})).data?.owner,owner);
  console.log('Updated the web and service builds with the same store',manifest.sha256.slice(0,12),current.slice(0,12));

  const added:Block={id:randomUUID(),kind:'text',text:second};
  const attachment:Block={id:randomUUID(),kind:'field.v2',unit:'m',caption:'Bẹ́ẹ̀ ni. 水の深さ',values:[1.5,null]};
  const change=async (blocks:Block[],revision:number)=>{
    const reply=await call(page,{action:'blocks',owner,operation:randomUUID(),note:base.id,base:revision,blocks});
    assert.equal(reply.receipt?.revision,revision+1);
  };
  await change([added,attachment,text],1);
  relay.faults.delete('iPhone');
  // Build 10 started persisting the authorized device with each queue entry.
  // Older entries require explicit confirmation, even with the same session.
  if(earlierPhone!==devices && originalVersion<10) {
    const attempts=relay.saves.length;
    await devices.apple('iPhone','testReadMigratedQueue');
    assert.equal(relay.saves.length,attempts);
    assert.equal((await call(page,{action:'read'})).data!.devices.length,2);
    await devices.apple('iPhone','testResumeMigratedQueue');
    console.log('An Apple app upgrade retained the session, held the old queue, then resumed the original save.');
  }
  // Keep clients with enrollment-aware queues installed through the second
  // edit. They must actually read the opaque field before editing beside it.
  const editor=originalVersion>=10?earlierPhone:devices;
  await editor.apple('iPhone','testReopenMovedBlock');
  await editor.verifyInstalledPhone();
  const moved=(await call(page,{action:'read'})).data!;
  assert.deepEqual(moved.devices.map(d=>d.id).sort(),enrolled.map(d=>d.id).sort());
  assert.equal(moved.worker.checks,undefined);
  assert.equal(moved.worker.jobs?.length ?? 0,0);
  assert.equal(moved.reviews.length,0);
  assert.deepEqual(moved.notes[0].blocks,[added,attachment,{...text,text:updated}]);
  const delivered=relay.saves.filter(s=>s.receipt?.revision===3);
  assert.equal(delivered.length,1);
  assert.equal(delivered[0].receipt?.device,phone[0].id);
  assert.deepEqual(delivered[0].write,relay.saves.find(s=>s.fault==='offline')!.write);
  console.log('Verified one delivered edit on the original enrollment.');

  relay.faults.set('iPhone','offline');
  await editor.apple('iPhone','testEditRemovedBlockOffline');
  await editor.verifyInstalledPhone();
  const queued=relay.saves.at(-1)!;
  assert.equal(queued.fault,'offline');
  assert.equal(queued.write.base,3);
  assert.equal(queued.write.text,correction);
  const kept=[attachment,{...text,text:updated}];
  await change(kept,3);
  assert.equal(relay.saves.at(-1)?.write.block,added.id);
  relay.faults.delete('iPhone');
  await devices.apple('iPhone','testRecoverRemovedBlockAsCopy');
  await devices.verifyInstalledPhone();
  console.log('Verified installed Apple builds',originalVersion,currentVersion,'with offline editing beside an unknown block.');
  await relay.restart();
  const end=(await call(page,{action:'read'})).data!;
  assert.equal(end.notes.length,2);
  assert.equal(end.reviews.length,0);
  const retained=end.notes.find(n=>n.id===base.id)!;
  const recovered=end.notes.find(n=>n.id!==base.id)!;
  assert.equal(retained.revision,4);
  assert.equal(recovered.revision,1);
  assert.deepEqual(retained.blocks,kept);
  assert.equal(recovered.title,noteTitle);
  assert.equal(firstText(recovered),correction);
  assert.deepEqual(recovered.blocks.slice(1),kept);
  assert.equal(relay.saves.filter(s=>s.receipt?.review).length,1);
  for (const note of end.notes) {
    await page.goto('/app/'+note.id);
    await expect(page.getByLabel('Note text')).toHaveValue(firstText(note));
    await expect(page.getByText('Preserved field.v2 block · Read only',{exact:true})).toBeVisible();
  }
  assert.deepEqual(relay.errors,[]);
  console.log('The moved text kept its ID. The removed paragraph was recovered as a separate copy. Both retained the unknown block.');
} finally {
  await browser.close();
  await relay.close();
}
