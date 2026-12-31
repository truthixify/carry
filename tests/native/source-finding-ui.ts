// The loopback service supplies two invented corrections from its Box
// sample. Only taps in the installed apps write or re-cite the finding.
import {strict as assert} from 'node:assert';
import {randomUUID as id} from 'node:crypto';
import {isolatedUI} from './isolated-ui.ts';
import type {Account} from '../../lib/carry/contract.ts';

function initialNotes(owner:string) {
  const space=id(),note=id(),block=id();
  return [
    {action:'space',owner,operation:id(),space,title:'Survey'},
    {action:'save',owner,operation:id(),space,note,block,base:0,title:'Riverside notes',text:'The first reading was clear.'},
    {action:'box',owner,operation:id(),space,command:{kind:'connect',account:'field',purpose:'Verify a finding',exportCopies:false}},
  ];
}
function change(account:Account,scenario:'revised'|'corrected') {
  const link=account.library!.box![0];
  assert(link.sample&&link.account==='field'&&link.space===account.notes[0].space);
  if(link.scenario===scenario)return [];
  const send=(command:object)=>({action:'box',owner:account.owner,space:link.space,operation:id(),command:{connection:link.id,...command}});
  return [send({kind:'simulate',scenario}),send({kind:'refresh'})];
}
await isolatedUI([
  ['iPad','testCiteReorderedValueInDraft'],
  ['iPhone','testPhoneStillHasOnlyTheOriginalBeforeFindingSave'],
  ['iPad','testPublishReviewedFindingAfterRestart'],
  ['iPhone','testPhoneRecitesOneChangedFinding'],
  ['iPad','testReadCorrectedFindingAndExactRevision'],
],account=>{
  const [note]=account.notes;
  assert.equal(note.revision,3);
  assert.equal(note.blocks.length,3);
  assert.equal(note.blocks[0].text,'The first reading was clear.');
  assert.equal(note.blocks[1].text,'West reported 36 responses');
  assert.equal(note.blocks[2].block,note.blocks[1].id);
  const claims=account.library!.claims!;
  assert.equal(claims.length,1);
  const claim=claims[0];
  assert.equal(claim.claim,note.blocks[2].id);
  assert.equal(claim.source.revision,'104');
  assert.equal(claim.state,'valid');
  assert.equal(claim.before?.value,'36');
  assert.deepEqual(claim.source.position,{kind:'cell',row:'West',key:'Place',column:'Responses'});
  assert.equal(account.library!.decisions!.filter(d=>d.evidence).length,1);
  assert.equal(account.library!.decisions!.filter(d=>d.evidence)[0].state,'completed');
  assert.equal(account.reviews.length,0);
  return 'Tablet cited one reordered sample cell, kept a private draft through relaunch and saved it. Phone re-cited the correction. Tablet reopened the exact source. One completed evidence review.';
},{
  initialNotes,
  beforeStage:{
    testCiteReorderedValueInDraft:account=>change(account,'revised'),
    testPhoneStillHasOnlyTheOriginalBeforeFindingSave(account) {
      assert.equal(account.notes[0].revision,1);
      assert.equal(account.notes[0].blocks.length,1);
      assert.equal(account.library?.claims?.length??0,0);
      return [];
    },
    testPhoneRecitesOneChangedFinding(account){
      if(account.notes[0].revision===3)return [];
      assert.equal(account.notes[0].revision,2);
      assert.equal(account.notes[0].blocks[1].text,'West reported 38 responses');
      const claim=account.library!.claims![0];
      assert.equal(claim.source.revision,'102');
      assert.equal(claim.before?.value,'38');
      return change(account,'corrected');
    },
  },
});
