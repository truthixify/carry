import test,{ type TestContext } from 'node:test';
import { strict as assert } from 'node:assert';
import { randomUUID as id } from 'node:crypto';
import { mkdirSync,writeFileSync } from 'node:fs';
import { join } from 'node:path';
import sharp from 'sharp';
import { fixture } from './workspace-fixture.ts';
import { prepare,download,review,apply } from './interchange.ts';
import { fileBlock,linkedFile } from '../lib/carry/sources.ts';
import { unpack } from '../lib/carry/archive.ts';
import { page } from './paper-fixture.ts';
import { silence } from './source-files.ts';
import type { Block } from '../lib/carry/contract.ts';

function artifact(name:string,data:Buffer|string) {
  if(process.env.CARRY_QA_ART!=='1') return;
  const run=process.env.CARRY_QA_DEVICE_RUN;
  if(run) assert.match(run,/^apple-qa-[A-Za-z0-9]{8}$/);
  const folder=run?join('tmp',run,'examples'):join('tmp','m2','interchange');
  mkdirSync(folder,{recursive:true});
  writeFileSync(join(folder,name),data);
}
async function survey(t:TestContext) {
  const f=fixture(t),a=f.device(),space=a.create(id(),'Lagos Lagoon · Field study');
  const figure=await sharp(Buffer.from('<svg width="720" height="310" xmlns="http://www.w3.org/2000/svg">'+
    '<rect width="720" height="310" rx="8" fill="#eef4f0"/>'+
    '<path d="M35 255 H675 M35 190 H675 M35 125 H675 M35 60 H675" stroke="#b4c9bf" opacity=".6"/>'+
    '<path d="M40 210 L140 132 L240 164 L340 143 L440 98 L540 149 L640 62" fill="none" stroke="#29715a" stroke-width="6"/>'+
    '<path d="M40 230 L140 208 L240 176 L340 192 L440 125 L540 171 L640 148" fill="none" stroke="#b1763e" stroke-width="6"/>'+
    '</svg>')).png().withExif({IFD0:{Artist:'PRIVATE_CAMERA_OWNER'}}).toBuffer();
  async function add(name:string,body:string|Buffer) {
    const data=Buffer.from(body),file=id();
    await a.upload({...a.mutation(),action:'importSource',space,file,name,bytes:data.length,data:data.toString('base64')});
    return a.read().library!.files!.find(m=>m.file===file)!;
  }
  const counts=await add('Readings.csv','Station,Reading,Unit\nNorth,40,mg/L\nSouth,29,mg/L');
  const img=await add('Daily readings.png',figure);
  const audio=await add('PRIVATE_RECORDING.wav',silence());
  const restricted=await add('PRIVATE_FILE.txt','PRIVATE_FILE_CONTENT');
  const personal=a.write(space,'PRIVATE_WORDS','PRIVATE_DIARY');
  a.send({...personal,operation:id(),base:1,blocks:[{id:personal.block,kind:'text',text:personal.text},fileBlock(restricted,id())]});
  a.send({...personal,operation:id(),base:2,blocks:[{id:personal.block,kind:'text',text:personal.text}]});
  a.organize(space,{kind:'file',note:personal.note,tags:[],private:true,pinned:false});
  const text='North station measured 40 mg/L. A second sample confirmed the first result.';
  const n=a.write(space,text,'Water quality');
  const ink=page(1);
  const lines=Array.from({length:84},(_,i)=>['Sample '+String(i+1).padStart(3,'0'),String(40+i%6),'Clear at the north bank']);
  const quote={kind:'annotation',revision:1,block:n.block,excerpt:'40',start:text.indexOf('40'),end:text.indexOf('40')+2};
  const blocks:Block[]=[
    {kind:'text',id:id(),style:'subheading',text:'Observations'},
    {kind:'text',id:n.block,text,marks:[{id:id(),start:0,end:13,style:'bold'}],hidden:'PRIVATE_METADATA'},
    {kind:'text',id:id(),text:'Café · São Paulo · Αθήνα · 東京 · مرحبا · Україна · H₂O · 21°C'},
    {...quote,id:id(),style:'citation',text:'Station measurements',author:'PRIVATE_AUTHOR',
      evidence:{file:counts.file,revision:counts.revision,capturedAt:counts.capturedAt,
        position:{kind:'cell',key:'Station',row:'North',column:'Reading',unitColumn:'Unit'}}},
    {...quote,id:id(),style:'comment',text:'PRIVATE_COMMENT',author:'PRIVATE_AUTHOR'},
    fileBlock(img,id()),fileBlock(audio,id()),
    {kind:'text',id:id(),style:'heading',text:'Field readings'},
    {kind:'table',id:id(),rows:[['Observation','Value (mg/L)','Condition'],...lines]},
    {...fileBlock(img,id(),ink.id),paperTurns:1},
    {kind:'sticker',id:id(),page:ink.id,x:632,y:116,width:72,height:256,text:'Survey turn',paperTurns:1,paperSize:22},
    {kind:'sticker',id:id(),page:ink.id,x:96,y:350,width:535,height:84,text:'North inlet, measured at noon.'},
  ];
  a.send({...n,operation:id(),base:1,title:'Water quality at the inlet',blocks,pages:[ink]});
  const proposal=a.send({...n,operation:id(),base:1,title:'PRIVATE_PROPOSAL',text:'UNACCEPTED_DRAFT'});
  assert(proposal.receipt?.review);
  return {f,a,space,n,ink,counts,img,audio,restricted};
}

async function readPDF(data:Buffer) {
  const {getDocument}=await import('pdfjs-dist/legacy/build/pdf.mjs');
  const reader=getDocument({data:Uint8Array.from(data),useWorkerFetch:false,disableFontFace:true,
    useSystemFonts:false,maxImageSize:18000000,stopAtErrors:true,verbosity:0});
  const contents:string[]=[];
  try {
    const doc=await reader.promise;
    assert.equal(await doc.getAttachments(),null);
    const meta=await doc.getMetadata();
    assert.equal(meta.metadata,null);
    assert(!('Author' in meta.info)&&!('CreationDate' in meta.info)&&!('Creator' in meta.info));
    for(let i=1;i<=doc.numPages;i++) {
      const sheet=await doc.getPage(i);
      const lines=await sheet.getTextContent();
      assert.deepEqual(await sheet.getAnnotations(),[]);
      contents.push(lines.items.map(item=>'str' in item?item.str:'').join(' ').replace(/\s+/gu,' '));
    }
  } finally {await reader.destroy();}
  return contents;
}

test('clean submission and annotated PDF coexist with Unicode, long table, placed figure, references and no private metadata',async t=>{
  const {a,space}=await survey(t);
  const clean=await prepare(a,space,{format:'pdf'});
  const annotated=await prepare(a,space,{format:'pdf',annotations:true});
  assert.equal(clean.report!.citations,1);
  assert.equal(clean.report!.annotations,0);
  assert.equal(annotated.report!.annotations,1);
  assert.equal(clean.report!.notes,1);
  assert.equal(clean.report!.tables,1);
  for(const reason of ['Unaccepted edits','Private notes','Recordings','Comments and questions']) {
    assert(clean.report!.omissions.some(o=>o.reason===reason&&o.count===1),reason);
  }
  const bytes=await download(a,clean),marked=await download(a,annotated);
  artifact('clean.pdf',bytes);
  artifact('annotated.pdf',marked);
  artifact('clean-report.json',JSON.stringify(clean.report,null,2));
  artifact('annotated-report.json',JSON.stringify(annotated.report,null,2));
  const pages=await readPDF(bytes),notes=await readPDF(marked);
  assert.equal(pages.length,clean.report!.printPages);
  assert(pages.length>=5);
  const content=pages.join(' ');
  assert.doesNotMatch(content,/PRIVATE|UNACCEPTED|Annotated copy/);
  assert.match(notes.join(' '),/PRIVATE_COMMENT/);
  assert.doesNotMatch(notes.join(' '),/PRIVATE_(?:CAMERA|AUTHOR|FILE|PROPOSAL|WORDS|RECORDING)|UNACCEPTED/);
  assert(!bytes.includes(Buffer.from('PRIVATE_CAMERA_OWNER')));
  for(const label of ['Café','São Paulo','Αθήνα','東京','مرحبا','Україна','Figure 1','North inlet, measured at noon.',
    'Survey turn','Station measurements','Readings.csv','Row 2','References']) assert(content.includes(label),label);
  assert(content.indexOf('Field readings')<content.indexOf('Sample 084'));
  assert(content.indexOf('Sample 084')<content.indexOf('Field notes 1'));
  assert(content.indexOf('Field notes 1')<content.indexOf('References'));
  assert.equal(content.match(/Sample \d{3}/g)?.length,84);
  for(const [i,p] of pages.entries()) {
    assert(p.includes((i+1)+' / '+pages.length));
    if(p.includes('Sample ')) assert(p.includes('Value (mg/L)'));
  }
  assert.deepEqual(await download(a,clean),bytes);
});

test('restore selected history, drawing, sources and citations without reactivating private notes or pending work',async t=>{
  const {a,space,f,ink,counts,n}=await survey(t);
  const x=await prepare(a,space,{history:true});
  const bytes=await download(a,x),files=await unpack(bytes);
  const manifest=JSON.parse(files.get('manifest.json')!.toString());
  assert.equal(manifest.notes.length,1);
  assert.equal(manifest.notes[0].versions.length,2);
  assert.equal(manifest.originals.length,2);
  assert(!JSON.stringify(manifest).includes('PRIVATE_'));
  assert(!JSON.stringify(manifest).includes('UNACCEPTED'));
  assert(![...files.keys()].some(k=>k.includes('PRIVATE_')));
  assert.equal(x.report!.citations,1);
  assert.equal(x.report!.omissions.find(o=>o.reason==='Recordings')?.count,1);
  const b=f.device('iPad','receiver');
  const preview=await review(b,new Map([['Lagoon.zip',bytes]]));
  artifact('editable.zip',bytes);
  artifact('export-report.json',JSON.stringify(x.report,null,2));
  artifact('import-report.json',JSON.stringify(preview.report,null,2));
  assert.equal(preview.report!.priorOmissions,x.report!.omissions.reduce((sum,o)=>sum+o.count,0));
  const receipt=apply(b,preview);
  const state=b.read(),newNote=state.notes[0];
  assert.equal(newNote.space,receipt.space);
  assert.notEqual(newNote.id,n.note);
  assert.equal(newNote.revision,2);
  assert.equal(newNote.pages?.[0].drawing,ink.drawing);
  assert.equal(newNote.pages?.[0].preview,ink.preview);
  assert.notEqual(newNote.pages?.[0].id,ink.id);
  const photo=newNote.blocks.find(b=>linkedFile(b)&&b.page);
  assert.equal(photo?.page,newNote.pages?.[0].id);
  assert.equal(photo?.paperTurns,1);
  const turned=newNote.blocks.find(b=>b.kind==='sticker'&&b.text==='Survey turn');
  assert.equal(turned?.paperTurns,1);
  assert.equal(turned?.paperSize,22);
  assert.equal(turned?.page,newNote.pages?.[0].id);
  assert.equal(state.reviews.length,0);
  const claim=state.library!.claims![0];
  assert.equal(claim.state,'valid');
  assert.notEqual(claim.source.file,counts.file);
  assert.equal(claim.note,newNote.id);
  assert.equal(state.library!.files!.find(m=>m.file===claim.source.file)!.digest,counts.digest);
  const old=await prepare(a,space,{note:n.note,revision:1});
  const early=JSON.parse((await unpack(await download(a,old))).get('manifest.json')!.toString());
  assert.equal(early.notes[0].versions.length,1);
  assert.equal(early.originals.length,0);
  assert.equal(early.notes[0].versions[0].revision,1);
});

test('unavailable source is identified before export, cancelled and retried without changing the saved paragraph',async t=>{
  const {a,space,f,counts,n}=await survey(t);
  const cached=await prepare(a,space);
  f.db.run("UPDATE source_files SET access='revoked' WHERE owner=? AND id=?",a.owner,counts.file);
  await assert.rejects(download(a,cached),/project changed/);
  const first=await prepare(a,space);
  assert(first.report!.omissions.some(o=>o.reason==='Unavailable source references'));
  assert.equal(first.report!.citations,0);
  await a.portable({kind:'discard',transfer:first.id});
  await assert.rejects(download(a,first),/unavailable/);
  const again=await prepare(a,space);
  const zip=await unpack(await download(a,again));
  assert(![...zip.keys()].some(k=>k.endsWith('Readings.csv')));
  const original=a.read().notes.find(s=>s.id===n.note)!;
  assert.equal(original.revision,2);
  assert.equal(original.blocks.find(b=>b.id===n.block)!.text,n.text);
  assert(original.blocks.some(b=>b.style==='citation'));
});
