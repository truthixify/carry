import {strict as assert} from 'node:assert';
import {initialNotes,digest} from './pdf-citation-fixture.ts';
import {isolatedUI} from './isolated-ui.ts';

await isolatedUI([
  ['iPad','testLinkSelectedPDFPageToDraft'],
  ['iPhone','testOpenLinkedPDFInOtherWindow'],
],account=>{
  assert.equal(account.notes.length,1);
  assert.equal(account.library?.files?.length,1);
  const note=account.notes[0];
  assert.equal(note.revision,2);
  assert.equal(note.blocks.length,3);
  const [,source,quote]=note.blocks;
  const meta=account.library!.files![0];
  assert.equal(meta.digest,digest);
  assert.equal(source.kind,'attachment');
  assert.equal(source.file,meta.file);
  assert.equal(source.digest,digest);
  assert.equal(source.revision,meta.revision);
  assert.equal(quote.style,'quote');
  assert.match(String(quote.text),/Estuary.*\n.*Field guide\.pdf.*p\. 2/i);
  const spots=source.pdfCitations as Record<string,Record<string,number|string>>;
  assert.deepEqual(Object.keys(spots),[quote.pdfCitation]);
  const point=spots[String(quote.pdfCitation)];
  assert.equal(point.page,1);
  assert.equal(point.digest,digest);
  // Core Graphics centers the small PDF at its native size on the drawing
  // surface. Undo that padding to compare with the original PDF coordinates.
  const width=900,height=width*620/460;
  const x=(edge:number|string)=>(Number(edge)/1_000_000*width-(width-460)/2);
  const y=(edge:number|string)=>(Number(edge)/1_000_000*height-(height-620)/2);
  assert(x(point.left)/460<0.23&&x(point.right)/460>0.32);
  assert(y(point.top)/620>0.28&&y(point.bottom)/620<0.48);
  // The word begins at x=96 and has a baseline 380 points above the bottom.
  assert(Math.abs(x(point.left)-96)<1);
  assert(Math.abs(x(point.right)-190.92)<1);
  assert(y(point.top)<620-380&&y(point.bottom)>620-380);
  assert(Math.abs(y(point.bottom)-y(point.top)-28)<1);
  assert(!JSON.stringify(note).includes('Private bank label'));
  return 'Original PDF unchanged. One linked quote, page two and the selected rectangle on iPhone. No margin note or workspace text query.';
},{initialNotes,noSearchText:true});
