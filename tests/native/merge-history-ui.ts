import {strict as assert} from 'node:assert';
import {isolatedUI} from './isolated-ui.ts';

await isolatedUI([
  ['iPhone','testBeginConcurrentReadingOnPhone'],
  ['iPad','testAppendOnTablet'],
  ['iPhone','testReviewAndCombineReadingsOnPhone'],
  ['iPad','testReadBothOriginalsAndLock'],
  ['iPhone','testReadBothOriginalsAndLock'],
],account=>{
  const first='The first reading was clear.';
  assert.equal(account.notes.length,1);
  assert.equal(account.reviews.length,0);
  const note=account.notes[0];
  assert.equal(note.revision,3);
  assert.equal(note.updatedBy,'iPhone');
  assert.equal(note.blocks[0].text,first+' A heron arrived.\n\n'+first+' Recorded by the bridge.');
  assert(!('hasOriginals' in note));
  return 'Both devices opened the combined paragraph and both original wordings in History. One accepted note, no open review.';
});
