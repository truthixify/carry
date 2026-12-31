import {strict as assert} from 'node:assert';
import {isolatedUI} from './isolated-ui.ts';

await isolatedUI([
  ['iPhone','testCreateOnPhone'],
  ['iPad','testSaveTwoSheetsForHandwrittenTask'],
  ['iPad','testLinkTheMiddleOfTheSecondSheet'],
  ['iPhone','testPhoneOpensHandwritingFromTask'],
],account=>{
  assert.equal(account.spaces.length,1);
  assert.equal(account.notes.length,1);
  assert.equal(account.library?.inkTasks,true);
  const note=account.notes[0];
  assert.equal(note.revision,2);
  assert.equal(note.pages?.length,2);
  const page=note.pages!.sort((a,b)=>a.rank-b.rank)[1];
  const tasks=account.spaces[0].organization?.tasks;
  assert.equal(tasks?.length,1);
  const task=tasks![0];
  assert.equal(task.note,note.id);
  assert.equal(task.title,'Check middle calculation');
  assert.equal(task.done,false);
  assert.deepEqual(task.ink,{page:page.id,stamp:page.stamp,x:0,y:333,width:1000,height:333});
  return 'One task points to the middle third of sheet two. Phone opened two strokes and relaunched without changing the note.';
});
