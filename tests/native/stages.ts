import { strict as assert } from 'node:assert';
import { expect, type Page } from '@playwright/test';
import { editable, type Note, type Reply } from '../../lib/carry/contract.ts';
import type { RecoveryRelay } from './relay.ts';

type Lab = { page:Page; relay:RecoveryRelay };
const first='The first reading was clear.';
const second=first+' A heron arrived.';
const bridge=second+' Recorded by the bridge.';
const final=bridge+' Rain began at noon.';
const alternate=second+' Two swans arrived.';
const resolved=final+'\n\n'+alternate;
const versions=[first,second,second,second,bridge,final,resolved];
const authors=['iPhone','iPhone','iPad','iPad','iPad','iPad','iPhone'];

export async function call(page:Page,body:object) {
  const result = await page.request.post('/api/carry',{data:body,headers:{'X-Carry':'v1'}});
  assert.equal(result.status(),200);
  return await result.json() as Reply;
}

async function verify({page,relay}:Lab,revision:number,reviews=0) {
  assert.deepEqual(relay.errors,[]);
  const account=(await call(page,{action:'read'})).data!;
  assert.equal(account.notes.length,1);
  const note=account.notes[0];
  assert.equal(note.revision,revision);
  assert.equal(note.title,'Riverside notes');
  assert.equal(account.reviews.length,reviews);
  if(reviews) assert.equal(account.reviews[0].write.text,alternate);
  const history=(await call(page,{action:'history',note:note.id})).history!.reverse();
  assert.equal(history.length,revision);
  for(const [index,item] of history.entries()) {
    assert.equal(item.id,note.id);
    assert.equal(item.revision,index+1);
    assert.equal(item.updatedBy,authors[index]);
    assert.equal(editable(item)?.text,versions[index]);
    assert.equal(item.pages?.length ?? 0,index>=2?1:0);
    if(index>3) assert.deepEqual(item.pages,history[3].pages);
  }
  await page.goto('/app/'+note.id);
  await expect(page.getByLabel('Note text')).toHaveValue(versions[revision-1]);
  await expect(page.getByText('Saved revision '+revision,{exact:true})).toBeVisible();
  if (revision>=3) await preview(page,note);
  console.log('Browser and service history agree through revision',revision,'with',reviews,'open reviews.');
  return history;
}

export async function preview(page:Page,note:Note) {
  const image=page.locator('.personal-editor .ink-sheet img');
  await image.scrollIntoViewIfNeeded();
  await expect(image).toHaveJSProperty('naturalWidth',1152);
  await expect(image).toHaveJSProperty('naturalHeight',1536);
  assert((await image.getAttribute('src'))==='data:image/png;base64,'+note.pages![0].preview);
}

export async function created(lab:Lab) { await verify(lab,1); }

export async function offline(lab:Lab) {
  const attempts=lab.relay.saves.filter(s=>s.label==='iPhone' && s.fault==='offline');
  assert(attempts.length>=1);
  assert(attempts.every(s=>s.write.text===second && !s.receipt));
  await verify(lab,1);
  const {page}=lab;
  await page.getByRole('button',{name:/Sync status/}).click();
  const dialog=page.getByRole('dialog');
  await expect(dialog.getByText(/Last successful sync/)).toBeVisible();
  assert(Number.isFinite(Date.parse(await dialog.locator('time').getAttribute('datetime') ?? '')));
  await page.keyboard.press('Escape');
}

export async function recovered(lab:Lab) {
  await verify(lab,2);
  const attempts=lab.relay.saves.filter(s=>s.label==='iPhone' && s.write.text===second);
  assert(attempts.length>=2);
  assert.deepEqual(attempts[0].write,attempts.at(-1)!.write);
  assert.equal(attempts.filter(s=>s.receipt?.revision===2).length,1);
}

export async function oneStroke(lab:Lab) {
  await verify(lab,3);
  const first=lab.relay.saves.find(s=>s.label==='iPad' && s.fault==='drop');
  assert.equal(first?.receipt?.revision,3);
  assert.equal(first?.write.pages?.length,1);
}

export async function twoStrokes(lab:Lab) {
  const history=await verify(lab,4);
  const entries=lab.relay.saves.filter(s=>s.label==='iPad' && s.receipt?.revision===3);
  assert.equal(entries.length,3);
  assert.deepEqual(entries.map(s=>s.fault),['drop','drop',undefined]);
  for (const entry of entries) {
    assert.deepEqual(entry.write,entries[0].write);
    assert.deepEqual(entry.receipt,entries[0].receipt);
  }
  const receipt=(await call(lab.page,{action:'receipt',operation:entries[0].write.operation})).receipt;
  assert.deepEqual(receipt,entries[0].receipt);
  const last=lab.relay.saves.find(s=>s.receipt?.revision===4);
  assert(last && last.write.operation!==entries[0].write.operation);
  assert.equal(last.write.base,3);
  const [firstPage,nextPage]=[history[2].pages![0],history[3].pages![0]];
  assert.equal(firstPage.id,nextPage.id);
  assert(firstPage.stamp!==nextPage.stamp && firstPage.preview!==nextPage.preview && firstPage.drawing!==nextPage.drawing);
  console.log('Three identical saves returned the same receipt. The second stroke has its own revision.');
}

export async function restart(lab:Lab) {
  await lab.relay.restart();
  await verify(lab,4);
}
export async function beforeTabletText(lab:Lab) {
  const phone=lab.relay.saves.find(s=>s.label==='iPhone' && s.write.text===alternate);
  assert(phone && !phone.receipt && phone.write.base===4);
  const attempt=lab.relay.saves.find(s=>s.label==='iPad' && s.write.base===4 && s.fault==='before');
  assert(attempt && !attempt.receipt && attempt.write.text===bridge);
  await verify(lab,4);
}
export async function firstTabletText(lab:Lab) {
  await verify(lab,5);
  const attempts=lab.relay.saves.filter(s=>s.label==='iPad' && s.write.base===4);
  assert.deepEqual(attempts[0].write,attempts.at(-1)!.write);
  assert.equal(attempts.filter(s=>s.receipt).length,1);
}
export async function lastTabletText(lab:Lab) { await verify(lab,6); }
export async function complete(lab:Lab,compareAll=false) {
  const history=await verify(lab,7);
  if (compareAll) {
    for (const device of ['iPad','iPhone'] as const) {
      const versions=lab.relay.histories.get(device);
      assert(versions && versions.length===history.length,device+' did not reopen the full history.');
      assert.deepEqual(versions,[...history].reverse(),device+' returned a different document history.');
    }
  }
  const proposal=lab.relay.saves.filter(s=>s.write.text===alternate);
  assert.equal(proposal.filter(s=>s.receipt?.review).length,1);
  assert.deepEqual(proposal.at(-1)!.write,proposal[0].write);
  await lab.page.getByRole('button',{name:'Revision history'}).click();
  const dialog=lab.page.getByRole('dialog');
  for (const revision of history) await expect(dialog.getByText(new RegExp('Revision '+revision.revision+'\\b','i')).first()).toBeVisible();
  await lab.page.keyboard.press('Escape');
}
