// Interrupt only this run’s private Carry Test store on the dedicated simulator pair.
import { strict as assert } from 'node:assert';
import { chmodSync, lstatSync, readFileSync, realpathSync } from 'node:fs';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { Devices } from './devices.ts';
import { coordinate } from './simulator.ts';

const devices=new Devices();

async function exercise(target:'iPhone'|'iPad') {
  const pad=target==='iPad';
  const before=pad?'The water is clear.':'A heron was here.';
  const after=before+(pad?' Three fish.':' Still waiting.');
  const handle=devices.user.handle;
  const {signal,storeRoot,finish}=await coordinate(devices,target,'testLocalSaveInterruption',true);
  const block=await signal('durable');
  const location=storeRoot();
  assert(location);
  const store=location;
  const file=join(store,'local.json');
  assert.equal(realpathSync(store),store);
  assert.equal(realpathSync(file),file);
  const mode=lstatSync(store).mode & 0o777;
  assert(mode & 0o200);
  function snapshot(expected:string) {
    const bytes=readFileSync(file);
    const book=JSON.parse(bytes.toString());
    assert(!book.account && book.drafts.length===1);
    const draft=book.drafts[0];
    assert(draft.write.owner==='guest' && draft.write.title===handle && draft.write.text===expected);
    assert.equal(draft.write.note,book.selected);
    assert(!draft.pending && Number.isFinite(draft.changed));
    const pages=draft.write.pages ?? [];
    assert(pages.length<=1);
    return {bytes,note:book.selected,changed:draft.changed,selection:book.selections[book.selected],page:pages[0]};
  }
  async function interrupt(start:()=>void,blocked:string,durable:Buffer) {
    let unblock;
    try {
      // Only this run's guest directory. The last atomic file stays readable.
      chmodSync(store,mode & ~0o222);
      start();
      unblock=await signal(blocked);
      assert(durable.equals(readFileSync(file)),'A refused save changed the durable draft');
    } finally {
      chmodSync(store,mode);
    }
    unblock();
  }
  const first=snapshot(before);
  await interrupt(block,'blocked',first.bytes);
  const draw=await signal('typed');
  const saved=snapshot(after);
  assert.equal(first.note,saved.note);
  assert(saved.changed>first.changed);
  assert.deepEqual(saved.selection,{start:after.length,length:0});
  assert(!saved.page);
  console.log(target,'recovered the unsaved edit, timestamp and cursor after retry and restart.');
  draw();

  async function rendered() {
    for(let attempt=0;attempt<50;attempt++) {
      const state=snapshot(after);
      const page=state.page;
      if (page?.preview) {
        assert.equal(page.format,'pencilkit-1');
        assert(page.id && page.stamp && page.drawing);
        assert.equal(Buffer.from(page.preview,'base64').subarray(0,8).toString('hex'),'89504e470d0a1a0a');
        return state;
      }
      await delay(200);
    }
    throw new Error(target+' did not render its saved drawing');
  }
  const addStroke=await signal('firstpage');
  const original=await rendered();
  await interrupt(addStroke,'inkblocked',original.bytes);
  const restart=await signal('inkstored');
  const retried=await rendered();
  assert.equal(original.page.id,retried.page.id);
  assert.notEqual(original.page.stamp,retried.page.stamp);
  assert(original.page.drawing!==retried.page.drawing && original.page.preview!==retried.page.preview);
  restart();
  await finish();
  const reopened=snapshot(after);
  assert.equal(reopened.note,first.note);
  assert(reopened.page.drawing===retried.page.drawing && reopened.page.preview===retried.page.preview);
  console.log(target,'recovered both strokes and their portable preview after retry and restart.');
  return {file,...reopened};
}

assert.equal(process.argv.length,2,'Run without arguments for both Apple simulators.');
const phone=await exercise('iPhone');
const pad=await exercise('iPad');
assert.notEqual(phone.note,pad.note);
assert.notEqual(phone.file,pad.file);
assert(readFileSync(phone.file).equals(phone.bytes),'iPad edits changed the iPhone file');
console.log('The two simulator stores stayed independent. No account or network was required.');
