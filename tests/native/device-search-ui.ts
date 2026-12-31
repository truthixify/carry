import {strict as assert} from 'node:assert';
import {isolatedUI} from './isolated-ui.ts';

await isolatedUI([
  ['iPhone','testSearchDraftWithoutSendingQuery'],
  ['iPad','testSearchAcceptedTextOnlyOnTablet'],
],account=>{
  assert.equal(account.notes.length,1);
  assert.equal(account.notes[0].revision,1);
  assert.equal(account.notes[0].blocks[0].text,'The first reading was clear.');
  return 'Phone reopened its draft. Tablet found only the accepted version. No search text left either simulator.';
},{noSearchText:true});
