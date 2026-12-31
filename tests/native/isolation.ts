// Fresh local accounts and isolated app containers only. Nothing goes to WorkOS or the hosted service.
import { strict as assert } from 'node:assert';
import { randomUUID } from 'node:crypto';
import { chromium, expect, type Page } from '@playwright/test';
import { editable, firstText, type DeviceLabel, type Note } from '../../lib/carry/contract.ts';
import { Devices, sampleUser, type Credentials } from './devices.ts';
import { RecoveryRelay, origin } from './relay.ts';
import { call, preview } from './stages.ts';

const devices=new Devices();
await devices.check();
const browser=await chromium.launch();
const relay=new RecoveryRelay(devices.directory);
const title='Riverside notes';
const first='A shaded inlet.';
const second=first+' Low tide.';
const third=second+' A shell on the bank.';
const other='A dry channel.';

async function snapshot(page:Page) {
  return (await call(page,{action:'read'})).data!;
}

async function create(user:Credentials) {
  const page=await browser.newPage({baseURL:origin});
  await page.goto('/signup');
  await page.getByLabel('Username').fill(user.handle);
  await page.getByLabel('Passphrase',{exact:true}).fill(user.password);
  await page.getByRole('button',{name:'Create account',exact:true}).click();
  await page.getByRole('button',{name:'Open workspace',exact:true}).click();
  await page.getByRole('button',{name:/Sync status/}).waitFor();
  const account=await snapshot(page);
  assert.equal(account.notes.length+account.spaces.length,0);
  return page;
}

async function revoke(page:Page,label:DeviceLabel) {
  const {owner,devices}=await snapshot(page);
  const matches=devices.filter(d=>d.label===label);
  assert.equal(matches.length,1);
  await call(page,{action:'revoke',owner,device:matches[0].id});
  assert(!(await snapshot(page)).devices.some(d=>d.id===matches[0].id));
}

async function inspect(page:Page,expected:string[]) {
  assert.deepEqual(relay.errors,[]);
  const {notes,reviews,spaces}=await snapshot(page);
  assert.equal(notes.length,1);
  assert.equal(spaces.length,1);
  assert.equal(spaces[0].title,'My notes');
  assert.equal(reviews.length,0);
  const note=notes[0];
  const versions=(await call(page,{action:'history',note:note.id})).history!.reverse();
  assert.equal(versions.length,expected.length);
  assert.equal(note.revision,expected.length);
  for (const [index,item] of versions.entries()) {
    assert.equal(item.title,title);
    assert.equal(editable(item)?.text,expected[index]);
    assert.equal(item.pages?.length ?? 0,expected[0]===other?0:1);
    assert.deepEqual(item.pages,versions[0].pages);
  }
  await page.goto('/app/'+note.id);
  await expect(page.getByLabel('Note text')).toHaveValue(expected.at(-1)!);
  if (note.pages?.length) await preview(page,note);
  else await expect(page.locator('.ink-sheet img')).toHaveCount(0);
  return note;
}

// Measure the actual rendered stroke. New bytes alone need not mean the ink moved.
async function penBounds(page:Page) {
  return page.locator('.personal-editor .ink-sheet img').evaluate(node=>{
    const image=node as HTMLImageElement;
    const canvas=document.createElement('canvas');
    canvas.width=image.naturalWidth;
    canvas.height=image.naturalHeight;
    const ctx=canvas.getContext('2d')!;
    ctx.drawImage(image,0,0);
    const pixels=ctx.getImageData(0,0,canvas.width,canvas.height).data;
    let left=canvas.width, right=0, top=canvas.height, bottom=0;
    for(let i=0;i<pixels.length;i+=4) {
      if(pixels[i+3]<128 || Math.max(pixels[i],pixels[i+1],pixels[i+2])>=155) continue;
      const x=(i/4)%canvas.width, y=Math.floor(i/4/canvas.width);
      left=Math.min(left,x);
      right=Math.max(right,x);
      top=Math.min(top,y);
      bottom=Math.max(bottom,y);
    }
    return {left,right,top,bottom};
  });
}

async function verifyPrivateLink(page:Page,note:Note) {
  const result=await page.request.post('/api/carry',{headers:{'X-Carry':'v1'},data:{action:'history',note:note.id}});
  assert.equal(result.status(),404);
  const data=await result.text();
  assert(firstText(note).length>0 && !data.includes(firstText(note)));
  assert(!data.includes(note.title) && !data.includes('"pages"'));
  await page.goto('/app/'+note.id);
  await expect(page.getByText(/unavailable|not available|couldn.t find|can.t open|not found/i).first()).toBeVisible();
  await expect(page.getByLabel('Note text')).toHaveCount(0);
  await expect(page.locator('.ink-sheet img')).toHaveCount(0);
}

try {
  await relay.start();
  const a=devices.user, b=sampleUser();
  const owner=await create(a), otherOwner=await create(b);
  const otherId=(await snapshot(otherOwner)).owner;
  assert.notEqual((await snapshot(owner)).owner,otherId);
  await call(otherOwner,{action:'save',owner:otherId,note:randomUUID(),block:randomUUID(),operation:randomUUID(),
    space:randomUUID(),spaceTitle:'My notes',base:0,title,text:other});
  devices.user=b;
  await devices.apple('iPad','testDeclineGuestCopy');
  const bNote=await inspect(otherOwner,[other]);
  assert.equal(relay.saves.length,0);
  assert.deepEqual(relay.options,[{status:200,identity:'development'}]);

  devices.user=a;
  relay.faults.set('iPad','reject');
  await devices.apple('iPad','testCopyGuestAndRefuseUpload');
  assert.equal((await snapshot(owner)).notes.length,0);
  assert.equal(relay.saves.length,1);
  assert.equal(relay.saves[0].fault,'reject');
  relay.faults.delete('iPad');
  await devices.apple('iPad','testRetryGuestUpload');
  const aNote=await inspect(owner,[first]);
  assert.equal(relay.saves.length,2);
  assert.equal(relay.saves[1].receipt?.revision,1);
  assert.deepEqual(relay.saves[0].write.pages,relay.saves[1].write.pages);
  assert.notEqual(aNote.id,bNote.id);
  await verifyPrivateLink(otherOwner,aNote);
  await verifyPrivateLink(owner,bNote);
  console.log('Decline kept the guest original private. Explicit copy survived refusal and kept its editable page.');

  await devices.apple('iPhone','testReadPrivateCopy');
  relay.faults.set('iPhone','before');
  await devices.apple('iPhone','testLeavePrivateChangePending');
  const held=relay.saves.at(-1)!;
  assert(held.label==='iPhone' && held.fault==='before' && !held.receipt);
  assert.equal(held.write.text,first+' Red reeds.');
  await revoke(owner,'iPhone');
  relay.faults.delete('iPhone');
  devices.user=b;
  await devices.apple('iPhone','testRevokePhoneAndSignInAsOtherOwner');
  assert(relay.denied.some(e=>e.device==='iPhone' && e.action==='read'));
  await inspect(otherOwner,[other]);

  devices.user=a;
  const beforeDiscard=relay.saves.length;
  await devices.apple('iPhone','testDiscardAfterSigningInAgain');
  assert.equal(relay.saves.length,beforeDiscard);
  await inspect(owner,[first]);
  console.log('The returning owner cancelled discard, then discarded a paused save. No request left the phone.');

  const pendingIndex=relay.saves.length;
  const deniedIndex=relay.denied.length;
  relay.faults.set('iPhone','before');
  await devices.apple('iPhone','testQueuePrivateText');
  relay.faults.set('iPhone','offline');
  await devices.apple('iPhone','testReopenOfflineWithDraft');
  await inspect(owner,[first]);
  await revoke(owner,'iPhone');
  relay.faults.delete('iPhone');
  devices.user=b;
  await devices.apple('iPhone','testRevokePhoneAndSignInAsOtherOwner');
  assert(relay.denied.slice(deniedIndex).some(e=>e.device==='iPhone' && e.action==='read'));
  await inspect(otherOwner,[other]);

  devices.user=a;
  relay.faults.set('iPhone','before');
  await devices.apple('iPhone','testSignOutWithQueuedText');
  await inspect(owner,[first]);
  relay.faults.delete('iPhone');
  await devices.apple('iPhone','testReauthenticatePrivateOwner');
  await inspect(owner,[first,second]);
  const offers=relay.saves.slice(pendingIndex).filter(s=>s.label==='iPhone');
  assert(offers.length>=3);
  assert.equal(offers.filter(s=>s.receipt).length,1);
  for (const entry of offers) {
    assert.deepEqual(entry.write,offers[0].write);
    assert.equal(entry.write.text,second);
  }
  await devices.apple('iPhone','testVerifyPrivateDraft');
  await inspect(owner,[first,second,third]);
  await inspect(otherOwner,[other]);
  console.log('Revocation hid the old workspace. Sign-out preserved only the original owner’s private draft and queued request.');

  const before=await penBounds(owner);
  assert(before.right-before.left>500);
  const priorCount=relay.saves.length;
  await devices.apple('iPad','testMoveCopiedStroke');
  const current=await snapshot(owner);
  assert.equal(current.notes.length,1);
  assert.equal(current.reviews.length,0);
  const moved=current.notes[0];
  assert.equal(moved.id,aNote.id);
  assert.equal(moved.revision,4);
  assert.equal(moved.updatedBy,'iPad');
  assert.equal(editable(moved)?.text,third);
  assert.equal(moved.pages?.length,1);
  const source=aNote.pages![0], target=moved.pages![0];
  assert.equal(target.id,source.id);
  assert.equal(target.paper,source.paper);
  assert(target.stamp!==source.stamp && target.drawing!==source.drawing && target.preview!==source.preview);
  assert.equal(relay.saves.length,priorCount+1);
  assert.equal(relay.saves[priorCount].receipt?.revision,4);
  assert.equal(relay.saves[priorCount].receipt?.operation,relay.saves[priorCount].write.operation);
  await owner.reload();
  await preview(owner,moved);
  const after=await penBounds(owner);
  assert(Math.abs(before.left-after.left)<3 && Math.abs(before.right-after.right)<3);
  assert(after.top>before.top+80 && after.bottom>before.bottom+80);
  assert(Math.abs((after.bottom-after.top)-(before.bottom-before.top))<4);
  await verifyPrivateLink(otherOwner,moved);
  assert.deepEqual(relay.errors,[]);
  console.log('The iPad moved the copied stroke after two iPhone edits. One new receipt, same sheet, changed geometry.');
} finally {
  await browser.close();
  await relay.close();
}
