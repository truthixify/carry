import {strict as assert} from 'node:assert';
import {isolatedUI} from './isolated-ui.ts';

await isolatedUI([
  ['iPhone','testCreateOnPhone'],
  ['iPhone','testPrepareShortListOnPhone'],
  ['iPhone','testSendResumedAnswerOnPhone'],
  ['iPad','testReadAndDeclineAnswerOnTablet'],
  ['iPhone','testReadDeclinedAnswerOnPhone'],
],account=>{
  const first='The first reading was clear.';
  const words='Beside the gate.';
  assert.equal(account.notes.length,1);
  const note=account.notes[0];
  assert.equal(note.revision,1);
  assert.equal(note.updatedBy,'iPhone');
  assert.equal(note.blocks[0].text,first);
  const decisions=account.library?.decisions?.filter(d=>d.proposal.answer);
  assert.equal(decisions?.length,1);
  const decision=decisions![0];
  assert.equal(decision.space,note.space);
  assert.equal(decision.state,'declined');
  const {answer,effect}=decision.proposal;
  assert(answer && effect.kind==='edit');
  assert.equal(answer.block,note.blocks[0].id);
  assert.equal(effect.block,answer.block);
  assert.equal(effect.target.note,note.id);
  assert.equal(effect.target.revision,note.revision);
  assert.equal(answer.prompt,'Where was the marker?');
  assert.equal(answer.response,words);
  assert.equal(answer.clip,undefined);
  assert.equal(effect.text,first+' '+words);
  return 'One resumed answer. iPad declined the rewrite. iPhone retained the answer and the original paragraph.';
});
