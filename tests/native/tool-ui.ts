import {strict as assert} from 'node:assert';
import {isolatedUI} from './isolated-ui.ts';

await isolatedUI([
  ['iPhone','testCreateRegisterPreview'],
  ['iPad','testReviewLessonOnTablet'],
  ['iPhone','testReadRegisterOnPhone'],
],account=>{
  const tools=account.library?.tools;
  assert.equal(tools?.length,1);
  const entry=tools![0];
  assert.deepEqual(entry.history.map(e=>e.kind),['preview','activate','policy','add']);
  assert.equal(entry.report.totals[0].value,'4.5');
  assert.equal(account.notes.length,1);
  return 'Exactly one tool, four accepted operations and 4.5 credits.';
});
