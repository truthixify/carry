import {strict as assert} from 'node:assert';
import {randomUUID as id} from 'node:crypto';
import {isolatedUI} from './isolated-ui.ts';

const text='The first reading was clear.';
function initialNotes(owner:string) {
  const space=id();
  return [{action:'space',owner,operation:id(),space,title:'Rivers'},
    {action:'save',owner,operation:id(),space,note:id(),block:id(),title:'River measurements',text,base:0}];
}

await isolatedUI([
  ['iPad','testSelectAcrossIndependentWindowsThenReopenTheClosedDraft'],
],account=>{
  assert.equal(account.notes.length,1);
  assert.equal(account.notes[0].revision,1);
  assert.equal(account.notes[0].blocks[0].text,text);
  assert.equal(account.reviews.length,0);
  return 'Selected matching words in a second iPad window, edited them, closed and reopened that draft. Both drafts stayed on the tablet.';
},{initialNotes});
