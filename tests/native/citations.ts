// Each native client opens History and inspects the edited and restored versions.
// Compare every field sent to that client with the three browser snapshots.
import { strict as assert } from 'node:assert';
import { resolve } from 'node:path';
import { chromium } from '@playwright/test';
import { canonical } from '../../lib/carry/document.ts';
import { citedVersions } from '../cited-versions.ts';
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
  const history=await citedVersions(web,devices.user);
  assert.equal(history.length,3);
  const citation=history[0].blocks.find(b=>b.kind==='annotation')!;
  for(const version of history) {
    const block=version.blocks.find(b=>b.id===citation.block)!;
    assert.equal(String(block.text).slice(Number(citation.start),Number(citation.end)),'40 responses');
    assert.equal(citation.revision,1);
  }
  await relay.restart(build);
  const verify=(client:'iPhone'|'iPad')=>{
    const result=relay.histories.get(client);
    assert.equal(result?.length,3);
    assert(canonical(result)===canonical(history),'History mismatch on '+client);
    assert.deepEqual(relay.errors,[]);
    console.log(client,'matching citation, split, marks, table and restored version');
  };
  for(const target of ['iPhone','iPad'] as const) {
    await devices.apple(target,'testCitedVersions');
    verify(target);
  }
  console.log('Both Apple clients and the browser matched all three saved versions after restart.');
} finally {
  await browser.close();
  await relay.close();
}
