import {strict as assert} from 'node:assert';
import {randomUUID as id} from 'node:crypto';
import {isolatedUI} from './isolated-ui.ts';

const original='Low tide at dawn.',later='The first reading was clear.',neighbor='West bank.';
function initialNotes(owner:string){
  const space=id(),note=id(),block=id(),next=id();
  const save=(text:string,base:number)=>({action:'save',owner,operation:id(),space,note,block,base,
    title:'Field notes',text,blocks:[{id:block,kind:'text',text},{id:next,kind:'text',text:neighbor}],
    commands:[base?'edit':'insert']});
  return [{action:'space',owner,operation:id(),space,title:'Habitat'},save(original,0),save(later,1)];
}
await isolatedUI([
  ['iPhone','testChooseEarlierParagraphWithUnsentNeighbor'],
  ['iPad','testOnlySavedParagraphsBeforePhoneSave'],
  ['iPhone','testSaveSelectedParagraphAfterRestart'],
  ['iPad','testReadBothParagraphsAfterPhoneSave'],
],account=>{
  assert.equal(account.notes.length,1);
  const note=account.notes[0];
  assert.equal(note.revision,3);
  assert.deepEqual(note.blocks.map(block=>block.text),[original,neighbor+' Reed beds.']);
  assert(!note.fromRevision);
  assert.equal(account.reviews.length,0);
  return 'One selected paragraph and its edited neighbor survived relaunch. iPad saw both only after Save. Revision 3, no restore or conflict.';
},{initialNotes});
