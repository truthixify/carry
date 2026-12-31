// Supply an invented file only in this disposable Carry Test run. All user
// actions, reservations, partial uploads and receipts use the installed app.
import {strict as assert} from 'node:assert';
import {createHash} from 'node:crypto';
import {existsSync,lstatSync,mkdirSync,realpathSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {loopback,store} from './apple-simulators.ts';
import {isolatedUI} from './isolated-ui.ts';

const file=Buffer.from('Observe the bank.\n'.repeat(24000));
const name='Shoreline inventory.txt';
const sha=(data:Buffer|string)=>createHash('sha256').update(data).digest('hex');
await isolatedUI([
  ['iPhone','testCreateOnPhone'],
  ['iPhone','testStartTemporaryUpload'],
  ['iPhone','testReleaseTemporaryUpload'],
  ['iPhone','testRetryReleasedCapture'],
  ['iPhone','testChooseReplyLanguageAfterRetry'],
  ['iPad','testTabletFindsSavedPassageAndExcludesUnfiledCapture'],
],account=>{
  assert.equal(account.notes.length,1);
  assert.equal(account.notes[0].revision,1);
  assert.equal(account.library?.profile?.values.responseLanguage,'ar');
  assert.equal(account.notes[0].blocks[0].text,'The first reading was clear.');
  const clips=account.library?.captures;
  assert(clips&&clips.length===1);
  assert.equal(clips[0].name,name);
  assert.equal(clips[0].bytes,file.length);
  assert.equal(clips[0].device,'iPhone');
  assert(!clips[0].note);
  return 'One iPhone reservation released. Original retained through relaunch. Explicit retry delivered one unfiled capture. iPad answered locally in Arabic using the saved note only.';
},{
  noSearchText:true,
  interruptUploadDuring:['testStartTemporaryUpload','testReleaseTemporaryUpload'],
  afterStage(method,directory){
    if(!['testStartTemporaryUpload','testReleaseTemporaryUpload','testRetryReleasedCapture'].includes(method))return;
    const db=new DatabaseSync(join(directory,'accounts.sqlite'),{readOnly:true});
    try{
      const paused=method==='testStartTemporaryUpload',retried=method==='testRetryReleasedCapture';
      const slots=db.prepare('SELECT size FROM capture_uploads').all();
      const chunks=db.prepare('SELECT offset,length(bytes) AS size FROM capture_parts').all();
      const receipts=db.prepare('SELECT count(*) AS n FROM capture_receipts').get();
      const clips=db.prepare('SELECT state,original FROM captures').all();
      assert.equal(slots.length,paused?1:0);
      assert.equal(chunks.length,paused?1:0);
      if(paused){
        assert.equal(slots[0].size,file.length);
        assert.equal(chunks[0].offset,0);
        assert.equal(chunks[0].size,192*1024);
      }
      assert.equal(receipts?.n,retried?1:0);
      assert.equal(clips.length,retried?1:0);
      if(retried){
        assert.equal(clips[0].state,'unfiled');
        assert(clips[0].original instanceof Uint8Array);
        assert.equal(sha(Buffer.from(clips[0].original)),sha(file));
      }
    }finally{db.close()}
  },
  beforeStage:{
    testStartTemporaryUpload(account,device){
      assert.equal(account.identity,'development');
      const root=store(device.id,device.run);
      assert(root&&realpathSync(root)===root);
      const key=sha(loopback+'\n'+account.owner);
      assert(lstatSync(join(root,key+'.json')).isFile(),'Missing the isolated phone notebook.');
      let path=root;
      for(const label of ['Inbox',key]){
        path=join(path,label);
        if(!existsSync(path))mkdirSync(path,{mode:0o700});
        assert(lstatSync(path).isDirectory()&&realpathSync(path)===path);
      }
      // Retry uses the same local item even after a failed test interaction.
      const hex=sha('Local capture '+device.run);
      const id=[hex.slice(0,8),hex.slice(8,12),'4'+hex.slice(13,16),'9'+hex.slice(17,20),hex.slice(20,32)].join('-');
      const record=join(path,id+'.json'),bytes=join(path,id+'.data');
      if(!existsSync(record)){
        const item={id,name,bytes:file.length,sha256:sha(file),origin:'picked',capturedAt:Date.now()};
        writeFileSync(bytes,file,{flag:'wx',mode:0o600});
        writeFileSync(record,JSON.stringify(item),{flag:'wx',mode:0o600});
      }
      return [];
    },
  },
});
