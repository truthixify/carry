// The local sample stores new files in a dedicated database table. The
// service's real connector path and any external destination remain off.
import {strict as assert} from 'node:assert';
import {randomUUID as id} from 'node:crypto';
import {join} from 'node:path';
import {Database} from '../../lib/carry/database.ts';
import {isolatedUI} from './isolated-ui.ts';

const stages=[
  ['iPhone','testPrepareSelectedBoxCopy'],
  ['iPad','testApproveSingleBoxCopy'],
  ['iPhone','testRecheckDeliveredCopyOnPhone'],
  ['iPad','testTellChangedOriginalFromDeliveredCopy'],
] as const;
const title='Riverside notes',body='The first reading was clear.';
await isolatedUI(stages,account=>{
  assert.equal(account.notes.length,1);
  assert.equal(account.notes[0].title,title);
  assert.equal(account.notes[0].revision,1);
  assert.equal(account.notes[0].blocks[0].text,body);
  const {box,decisions,files}=account.library!;
  assert.equal(decisions?.length,1);
  assert.equal(box?.length,1);
  const [link]=box!,[result]=decisions!;
  assert(link.sample&&link.account==='field'&&link.folder==='71001');
  assert.equal(files?.[0].revision,'101');
  assert.equal(files?.[0].versions,1);
  assert.equal(link.scenario,'revised');
  assert.equal(result.state,'completed');
  assert.equal(result.history.filter(r=>r.state==='completed').length,1);
  assert(result.box?.sample&&result.box?.resultRevision==='1');
  assert.equal(result.box.file,link.file);
  assert.equal(result.box.revision,'101');
  assert.equal(result.box.connection,link.id);
  assert.equal(result.box.folder,link.folder);
  assert(result.box.item&&result.box.item!==link.item);
  return 'Phone chose the saved note and saw the destination. Tablet approved one sample copy. Phone compared both files and tablet distinguished a later source change. One independent sample file, no external write.';
},{
  initialNotes(owner){
    const space=id();
    return [{action:'space',owner,operation:id(),space,title:'Field notes'},
      {action:'save',owner,operation:id(),space,note:id(),block:id(),base:0,title,text:body},
      {action:'box',owner,operation:id(),space,command:{kind:'connect',account:'field',purpose:'Prepare the class report',exportCopies:true}}];
  },
  beforeStage:{
    testApproveSingleBoxCopy(account){
      const decisions=account.library!.decisions!;
      assert.equal(decisions.length,1);
      const e=decisions[0].proposal.effect;
      assert(e.kind==='outside'&&e.method==='export');
      assert.equal(e.message,title+'\n\n'+body);
      assert.equal(e.destination,'Field course · Box sample · folder 71001 · '+decisions[0].box!.name);
      return [];
    },
    testTellChangedOriginalFromDeliveredCopy(account){
      const link=account.library!.box![0];
      assert(link.sample&&link.account==='field'&&link.revision==='101');
      assert.equal(account.library!.decisions![0].state,'completed');
      if(link.scenario==='revised')return [];
      return [{action:'box',owner:account.owner,operation:id(),space:link.space,
        command:{kind:'simulate',connection:link.id,scenario:'revised'}}];
    },
  },
  afterStage(method,directory) {
    const db=new Database(join(directory,'accounts.sqlite'));
    try{
      const rows=db.all<{id:string;name:string;original:Uint8Array}>('SELECT id,name,original FROM box_sample_items');
      assert.equal(rows.length,method==='testPrepareSelectedBoxCopy'?0:1);
      if(rows.length) {
        assert.match(rows[0].name,/^Study notes · [a-f0-9-]{12}\.txt$/);
        assert.equal(Buffer.from(rows[0].original).toString(),title+'\n\n'+body);
      }
    } finally {db.close()}
  },
});
