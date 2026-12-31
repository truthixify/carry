import {strict as assert} from 'node:assert';
import {createHash,randomUUID as id} from 'node:crypto';
import {digest,document,initialNotes} from './pdf-citation-fixture.ts';
import {isolatedUI} from './isolated-ui.ts';
import type {Account} from '../../lib/carry/contract.ts';

const updated=await document(['Contents','Shoreline','Estuary']);
const sha256=createHash('sha256').update(updated).digest('hex');

function updateSource(account:Account){
  assert.equal(account.library?.files?.length,1);
  const source=account.library!.files![0];
  if(source.revision==='2'){
    assert.equal(source.digest,sha256);
    return [];
  }
  assert.equal(source.digest,digest);
  assert.equal(source.revision,'1');
  return [{action:'importSource',owner:account.owner,operation:id(),space:source.space,file:source.file,
    name:source.name,previous:source.revision,bytes:updated.length,sha256,data:updated.toString('base64')}];
}

await isolatedUI([
  ['iPad','testLinkSelectedPDFPageToDraft'],
  ['iPhone','testReviewMovedPDFAndReturnToOriginalQuotation'],
  ['iPad','testReviewMovedPDFAndReturnToOriginalQuotation'],
],account=>{
  assert.equal(account.notes.length,1);
  const note=account.notes[0];
  assert.equal(note.revision,2);
  assert.equal(note.blocks.length,3);
  const [,original,quote]=note.blocks;
  const current=account.library!.files![0];
  assert.equal(current.digest,sha256);
  assert.equal(current.revision,'2');
  assert.equal(original.file,current.file);
  assert.equal(original.digest,digest);
  assert.equal(original.revision,'1');
  assert.match(String(quote.text),/Estuary.*\n.*p\. 2/i);
  const pins=original.pdfCitations as Record<string,{page:number}>;
  assert.equal(pins[String(quote.pdfCitation)].page,1);
  assert(!JSON.stringify(note).includes('Private bank label'));
  return 'Reopened page 2, matched page 3 and returned to the original on both. Private copy on iPad only. No extra note revision.';
},{initialNotes,noSearchText:true,beforeStage:{testReviewMovedPDFAndReturnToOriginalQuotation:updateSource}});
