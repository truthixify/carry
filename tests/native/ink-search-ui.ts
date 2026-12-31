import {strict as assert} from 'node:assert';
import {execFileSync} from 'node:child_process';
import {mkdtempSync,readFileSync,rmSync,writeFileSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {randomUUID as id} from 'node:crypto';
import {isolatedUI} from './isolated-ui.ts';
import {sheet} from '../../lib/carry/paper.ts';

// The drawing and its preview come from PencilKit. Only the normal app can
// obtain a proposed line through Vision and accept it into the document.
function drawing(){
  // PencilKit persists its drawing replica ID using CFPreferences. The Swift
  // interpreter can lack a bundle ID. Run a short-lived, identified Mac CLI.
  const folder=mkdtempSync(resolve('tmp','ink-sample-'));
  try{
    const program=join(folder,'ink-sample'),plist=join(folder,'Info.plist'),source=join(folder,'main.swift');
    writeFileSync(plist,'<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.carrynotes.workspace.tests</string>'+
      '<key>CFBundleExecutable</key><string>ink-sample</string></dict></plist>');
    writeFileSync(source,['apple/CarryTests/SampleHandwriting.swift','tests/native/ink-search-preview.swift']
      .map(path=>readFileSync(path,'utf8')).join('\n'));
    execFileSync('xcrun',['swiftc',source,'-Xlinker','-sectcreate','-Xlinker','__TEXT',
      '-Xlinker','__info_plist','-Xlinker',plist,'-o',program],{timeout:60_000});
    return execFileSync(program,{encoding:'utf8',timeout:30_000});
  }finally{rmSync(folder,{recursive:true,force:true})}
}
function initialNotes(owner:string){
  const output=drawing();
  const page=sheet.parse({...JSON.parse(output),id:id(),stamp:id(),rank:0,label:'Observation',
    format:'pencilkit-1',paper:'blank',removed:false});
  const space=id();
  return [
    {action:'space',owner,operation:id(),space,title:'Watershed'},
    {action:'save',owner,operation:id(),space,note:id(),block:id(),base:0,
      title:'Riverside notes',text:'The first reading was clear.',pages:[page]},
  ];
}

await isolatedUI([
  ['iPad','testRecognizeAnotherNotebookAndLinkCorrection'],
  ['iPhone','testOpenCorrectedHandwritingFromParagraph'],
],account=>{
  assert.equal(account.notes.length,1);
  const note=account.notes[0];
  assert.equal(note.revision,2);
  assert.equal(note.title,'Riverside notes');
  assert.equal(note.pages?.length,1);
  assert.equal(note.blocks.length,2);
  const {text,inkSource}=note.blocks[1];
  assert.match(String(text),/^RIVER bank$/i);
  const page=note.pages![0];
  const region=inkSource as Record<string,number|string>;
  assert.equal(region.page,page.id);
  assert.equal(region.stamp,page.stamp);
  assert(Math.abs(Number(region.y)+Number(region.height)/2-660)<30);
  assert(Number(region.x)<180 && Number(region.x)+Number(region.width)>470);
  return 'iPad corrected a project handwriting match. iPhone reopened the original 10 strokes. One linked paragraph, no extra note or search request.';
},{noSearchText:true,initialNotes});
