// Only the dedicated simulator test bundle runs. No app installation or web UI.
import { strict as assert } from 'node:assert';
import { execFileSync, spawn } from 'node:child_process';
import {randomBytes,randomUUID} from 'node:crypto';
import { existsSync, mkdtempSync, mkdirSync,rmSync } from 'node:fs';
import { resolve,join } from 'node:path';
import {checkApp,dedicated} from './apple-simulators.ts';
import { sampleUser, type Credentials } from './devices.ts';
import { RecoveryRelay, origin } from './relay.ts';
import {seedLargeWorkspace} from './large-workspace.ts';
import {answerReport} from '../../lib/carry/support.ts';
import {Database} from '../../lib/carry/database.ts';
import { type Reply } from '../../lib/carry/contract.ts';

const app=resolve(process.env.CARRY_RECOVERY_PRODUCTS||'', 'Carry.app');
const testBundle=join(app,'PlugIns','CarryRecoveryTests.xctest');
assert(existsSync(testBundle),'Build LocalRecovery in the simulator-only recovery project.');
checkApp(app,'isolated');
const dev=join(process.env.DEVELOPER_DIR||execFileSync('xcode-select',['-p'],{encoding:'utf8'}).trim(),
  'Platforms/iPhoneSimulator.platform/Developer');
const device={iPad:process.env.CARRY_RECOVERY_PAD,iPhone:process.env.CARRY_RECOVERY_PHONE};
type Device=keyof typeof device;
for(const label of ['iPhone','iPad'] as const) {
  dedicated(device[label],label);
}

mkdirSync('tmp',{recursive:true});
const directory=mkdtempSync(resolve('tmp','apple-recovery-'));
const relay=new RecoveryRelay(directory);
async function post(body:object,token?:string) {
  const response=await fetch(origin+'/api/carry',{method:'POST',redirect:'error',body:JSON.stringify(body),
    headers:{'content-type':'application/json','x-carry':'v1','x-carry-client':'native',...(token&&{authorization:'Bearer '+token})}});
  assert.equal(response.status,200);
  return await response.json() as Reply;
}
async function create(large=false,paired=false){
  const user=sampleUser();
  const owner=await post({action:'register',label:'iPhone',...user});
  assert(owner.token&&owner.data?.identity==='development');
  if(large)await seedLargeWorkspace(join(directory,'accounts.sqlite'),owner.data);
  if (paired) {
    const space=randomUUID(),account=owner.data.owner;
    await post({action:'space',owner:account,space,operation:randomUUID(),title:'Water samples'},owner.token);
    const first=await post({action:'save',owner:account,operation:randomUUID(),space,note:randomUUID(),base:0,
      block:randomUUID(),title:'Readings',text:'Reading 1 '.padEnd(2000,'x')},owner.token);
    assert.equal(first.receipt?.revision,1);
  }
  await post({action:'signOut',everywhere:false},owner.token);
  return user;
}
const trip={iPhone:randomUUID(),iPad:randomUUID()};
const focused=new Map<string,number>();
const wrapping=randomBytes(32).toString('base64');
async function run(label:Device,user:Credentials,method:string,stage='') {
  const suite=stage?'OfflineSessionTests':'LocalRecoveryTests';
  await new Promise<void>((yes,no)=>{
    const child=spawn('xcrun',['simctl','spawn',device[label]!,join(dev,'Library/Xcode/Agents/xctest'),
      '-XCTest','CarryRecoveryTests.'+suite+'/'+method,testBundle],{env:{
        NODE_ENV:'test',PATH:process.env.PATH,HOME:process.env.HOME,DEVELOPER_DIR:process.env.DEVELOPER_DIR,
        SIMCTL_CHILD_DYLD_LIBRARY_PATH:app+':'+dev+'/usr/lib',
        SIMCTL_CHILD_DYLD_FRAMEWORK_PATH:app+'/Frameworks:'+dev+'/Library/Frameworks:'+dev+'/Library/PrivateFrameworks',
        SIMCTL_CHILD_CARRY_HANDOFF_USER:user.handle,SIMCTL_CHILD_CARRY_HANDOFF_PASS:user.password,
        SIMCTL_CHILD_CARRY_RECOVERY_LABEL:label,
        ...(stage.startsWith('office')&&relay.testPublication&&{SIMCTL_CHILD_CARRY_VISITOR_TEST:relay.testPublication}),
        ...(stage&&{SIMCTL_CHILD_CARRY_TRIP_ID:trip[label],SIMCTL_CHILD_CARRY_TRIP_VAULT:wrapping,SIMCTL_CHILD_CARRY_TRIP_STAGE:stage}),
      },stdio:['ignore','pipe','pipe'],timeout:['testLargeWorkspaceOnDevice','testTwoDeviceLatency'].includes(method)?240_000:50_000});
    let text='';
    const append=(data:Buffer)=>{
      for(const row of data.toString().matchAll(/CARRY_SAMPLE (read|edit|index|search|save|reactivate|bytes|peer|ack) ([0-9. ]+)\n/g))
        console.log(label,row[1],row[2]);
      text=(text+data.toString()).slice(-6000);
    };
    child.stdout.on('data',append);child.stderr.on('data',append);
    child.on('error',no);
    child.on('close',code=>{
      if(['timerFinish','timerReview','timerCheck'].includes(stage)){
        const reading=/CARRY_SAMPLE focused ([0-9]+)/.exec(text);
        if(reading)focused.set(stage,Number(reading[1]));
      }
      if(code===0&&text.includes(method+"]' passed")&&text.includes('Executed 1 test, with 0 failures')) yes();
      else {
        // Diagnostics contain assertion locations only, never notes or login fields.
        const places=[...text.matchAll(/(?:LocalRecoveryTests|OfflineSessionTests|SpareAnswerRecovery)\.swift:\d+/g)].map(v=>v[0]);
        no(Error(label+' '+method+' '+stage+' failed at '+(places.join(', ')||'test startup')+' (exit '+code+')'));
      }
    });
  });
  console.log(label,method,stage,'passed');
}
try{
  await relay.startServiceOnly();
  const scenario=process.argv[2] || 'notes';
  const paired=scenario==='latency'||scenario==='constrained';
  const first=await create(scenario==='scale',paired),second=await create();
  if(scenario==='notes'){
    await run('iPhone',first,'testPhoneCopiesSavesAndReopens');
    assert.equal(relay.saves.length,1);
    assert.equal(relay.saves[0].receipt?.revision,1);
    let restarted=false;
    relay.faults.set('iPad','drop');
    relay.afterDroppedSave=async label=>{
      assert.equal(label,'iPad');
      await relay.restart();
      restarted=true;
      relay.faults.delete('iPad');
    };
    await run('iPad',first,'testTabletDeclinesCopyAndRecoversLostReceipt');
    assert(restarted);
    const accepted=relay.saves.filter(s=>s.label==='iPad' && s.receipt);
    assert.equal(accepted.length,2);
    assert.equal(accepted[0].fault,'drop');
    assert.deepEqual(accepted[0].receipt,accepted[1].receipt);
    assert.deepEqual(accepted[0].write,accepted[1].write);
    assert.equal(accepted[0].receipt?.revision,2);
    assert.equal(accepted[0].write.note,relay.saves[0].write.note);
    await run('iPhone',first,'testPhoneReopensAndRevokesTablet'); 
  } else if(scenario==='calendar'){
    await run('iPhone',first,'testPhoneCreatesCalendar');
    await relay.restart();
    const tablet=(stage:string)=>run('iPad',first,'testRunOfflineStage',stage);
    try {
      await tablet('calendarStart');
      await run('iPhone',first,'testPhoneReopensCalendar');
      await tablet('calendarReturn');
      await relay.restart();
      await run('iPhone',first,'testPhoneReopensRestoredTimeWithItsNewReminder');
    } finally {await tablet('clear');}
  } else if(scenario==='focusReturn'){
    const stage=(label:Device,step:string)=>run(label,first,'testRunOfflineStage',step);
    try {
      await stage('iPad','timerReceiver');
      await stage('iPhone','timerOffer');
      relay.faults.set('iPhone','offline');
      relay.dropFocusAcceptance=true;
      await stage('iPad','timerAccept');
      const lost=relay.focusChanges.find(item=>item.lost);
      assert(lost && lost.kind==='accept');
      await stage('iPhone','timerWriteOffline');
      await relay.restart();
      relay.dropFocusAcceptance=false;
      await stage('iPad','timerFinish');
      const accepted=relay.focusChanges.filter(item=>item.kind==='accept');
      assert.equal(new Set(accepted.map(item=>item.operation)).size,1);
      assert(accepted.some(item=>!item.lost));
      assert.deepEqual(lost.receipt,accepted.at(-1)?.receipt);
      relay.faults.delete('iPhone');
      await stage('iPhone','timerReview');
      const ignored=relay.focusChanges.filter(item=>item.receipt.ignored);
      assert.deepEqual(ignored.map(item=>item.kind),['pause','checkpoint']);
      await stage('iPad','timerCheck');
      const total=focused.get('timerFinish');
      assert(total && total>0);
      assert.equal(focused.get('timerReview'),total);
      assert.equal(focused.get('timerCheck'),total);
      console.log('Both devices retained exactly',total,'ms of focused work after recovery.');
      assert.equal(relay.options.length,2);
      console.log('One transfer after lost acceptance, one finished timer, both late controls acknowledged. Local checkpoint used only after review.');
    } finally {
      for(const label of ['iPad','iPhone'] as const)await stage(label,'clear');
    }
  } else if(scenario==='focus'){
    await Promise.all([run('iPhone',first,'testPhoneOffersRunningTimer'),run('iPad',first,'testTabletReceivesRunningTimer')]);
    await relay.restart();
    await run('iPhone',first,'testPhoneReturnsToFocusHistory');
  } else if(scenario==='spareAnswer'){
    const stage=(label:Device,step:string)=>run(label,first,'testRunOfflineStage',step);
    try {
      await stage('iPhone','shortQuestion');
      relay.faults.set('iPhone','offline');
      await stage('iPhone','shortDraft');
      await stage('iPhone','shortResume');
      assert.equal(relay.preparedAnswers.length,0);
      relay.faults.delete('iPhone');
      relay.dropAnswerReceipt=true;
      await stage('iPhone','shortLost');
      const lost=relay.preparedAnswers.find(v=>v.lost);
      assert(lost?.receipt.decision);
      await relay.restart();
      relay.dropAnswerReceipt=false;
      await stage('iPhone','shortSent');
      assert.equal(new Set(relay.preparedAnswers.map(v=>v.operation)).size,1);
      const recovered=relay.preparedAnswers.find(v=>!v.lost);
      assert.deepEqual(lost.receipt,recovered?.receipt);
      await stage('iPad','shortReview');
      await stage('iPhone','shortDeclined');
      assert.equal(relay.options.length,2);
      console.log('One answer, one filed AAC clip and one private question after a lost receipt, restart and decline.');
    } finally {
      for(const label of ['iPad','iPhone'] as const)await stage(label,'clear');
    }
  } else if(scenario==='spare'){
    await run('iPhone',first,'testPhoneFinishesSevenMinuteList');
    await relay.restart();
    await run('iPad',first,'testTabletAppliesTitleKeepsNewerParagraph');
    await run('iPhone',first,'testPhoneReopensChangedAnswer');
  } else if(scenario==='alerts'){
    const phone=(stage:string)=>run('iPhone',first,'testRunOfflineStage',stage);
    try {
      await phone('alertStart');
      await run('iPad',first,'testTabletArchivesWithoutResolvingAndSkipsOneWake');
      await relay.restart();
      await phone('alertReturn');
      await run('iPhone',first,'testRevisitNotificationAfterRestart');
    } finally {await phone('clear');}
  } else if(scenario==='windows'){
    const stage=(label:Device,step:string)=>run(label,first,'testRunOfflineStage',step);
    try{
      await stage('iPad','windowStart');
      assert.equal(relay.options.length,1);
      await relay.close();
      await stage('iPad','windowOffline');
      await stage('iPad','windowRecover');
      await relay.startServiceOnly();
      await stage('iPad','windowFirstSave');
      await relay.restart();
      await stage('iPad','windowSecondSave');
      assert.equal(relay.saves.length,3);
      const [initial,left,right]=relay.saves;
      assert.equal(initial.receipt?.revision,1);
      assert.equal(left.receipt?.revision,2);
      assert(right.receipt?.review);
      assert.equal(left.write.note,right.write.note);
      assert.equal(left.write.block,right.write.block);
      assert.notEqual(left.write.operation,right.write.operation);
      await relay.restart();
      await stage('iPad','windowResolve');
      assert.equal(relay.resolutions.length,1);
      assert.equal(relay.resolutions[0].input.review,right.receipt.review);
      assert.equal(relay.resolutions[0].receipt.revision,3);
      await stage('iPad','windowLatest');
      assert.equal(relay.options.length,1,'Restored windows must reuse the device session');
      await stage('iPhone','windowPhone');
      assert.equal(relay.options.length,2);
      assert.equal(relay.saves.length,3);
      console.log('Both offline editors recovered their own selection. One conflicting edit, one decision, one combined version on iPhone.');
    }finally{
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='offline'){
    const stage=(label:Device,step:string)=>run(label,first,'testRunOfflineStage',step);
    const pair=['iPhone','iPad'] as const;
    try {
      for(const label of pair) {
        relay.interruptParts=true;
        await stage(label,'prepare');
        relay.interruptParts=false;
        await relay.restart();
        await stage(label,'recover');
        const entries=relay.parts.filter(p=>p.label===label);
        const dropped=entries.find(p=>p.dropped);
        assert(dropped);
        const checked=entries.filter(p=>!p.dropped&&p.file===dropped.file);
        assert.deepEqual(checked.map(p=>p.offset),[0,196608,393216]);
        assert.equal(checked.reduce((sum,p)=>sum+p.length,0),432000);
        const pdf=entries.filter(p=>!p.dropped&&p.file!==dropped.file);
        assert.equal(pdf.length,1);
        const before=relay.parts.length;
        await stage(label,'repairReading');
        const repair=relay.parts.slice(before);
        assert.deepEqual(repair,pdf);
        console.log(label,'one damaged PDF replaced,',repair[0].length,'bytes. No intact reading fetched again.');
        await relay.close();
        await stage(label,'offline');
        await stage(label,'interruptEntry');
        await stage(label,'secondExit');
        await relay.startServiceOnly();
      }
      for(const label of pair)await stage(label,'return');
      const receipts=relay.saves.filter(s=>s.receipt?.revision===2);
      assert.equal(receipts.length,2);
      assert.equal(new Set(receipts.map(s=>s.receipt?.note)).size,2);
      assert.equal(new Set(receipts.map(s=>s.write.operation)).size,2);
    } finally {
      for(const label of pair)await stage(label,'clear');
    }
  } else if(scenario==='releaseUpload'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      relay.interruptUpload=true;
      await stage('iPhone','uploadHold');
      relay.interruptUpload=false;
      await stage('iPad','uploadOther');
      await stage('iPhone','uploadRelease');
      const before=relay.uploads;
      assert.equal(before.filter(v=>v.step==='release'&&v.status===200).length,1);
      assert.equal(before.filter(v=>v.step==='finish').length,0);
      const released=before.length;
      await relay.restart();
      await stage('iPhone','uploadSendAgain');
      await stage('iPad','uploadArrived');
      assert.equal(new Set(relay.uploads.map(v=>v.id)).size,1);
      assert.deepEqual(relay.uploads.slice(released).map(v=>v.step),['begin','part','part','part','finish']);
      assert.equal(relay.uploads.filter(v=>v.step==='finish'&&v.receipt?.file).length,1);
      console.log('One released reservation, no automatic resend after relaunch, one original received on iPad.');
    }finally{
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='uploads'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      relay.interruptUpload=true;
      await stage('iPhone','uploadInterrupted');
      assert.equal(new Set(relay.uploads.filter(x=>x.lost).map(x=>x.id)).size,2);
      relay.interruptUpload=false;
      await relay.restart();
      await stage('iPad','uploadClose');
      relay.dropUploadReceipt=true;
      await stage('iPhone','uploadResume');
      const lost=relay.uploads.find(x=>x.lost&&x.step==='finish');
      assert(lost?.receipt?.clip&&lost.receipt.note&&lost.receipt.file);
      assert.equal(lost.receipt.revision,1);
      relay.dropUploadReceipt=false;
      await relay.restart();
      await stage('iPhone','uploadRetry');
      await stage('iPad','uploadCheck');
      const upload=relay.uploads.filter(x=>x.id===lost.id);
      const sent=upload.filter(x=>x.step==='part'&&x.status===200);
      assert.deepEqual(sent.map(x=>x.offset),[0,196608,393216]);
      assert.equal(sent.reduce((sum,x)=>sum+x.length!,0),432000);
      assert.equal(upload.filter(x=>x.step==='finish').length,1);
      assert.equal(upload.at(-1)?.step,'begin');
      assert.deepEqual(upload.at(-1)?.receipt,lost.receipt);
      const closed=relay.uploads.filter(x=>x.id!==lost.id);
      assert(!closed.some(x=>x.receipt));
      assert.equal(closed.filter(x=>x.step==='part'&&x.status===200).length,1);
      assert.equal(relay.saves.filter(x=>x.write.title==='Independent edit'&&x.receipt?.revision===1).length,1);
      console.log('One file and parent receipt after a lost finish, 432000 accepted bytes. Closed project held, separate project saved.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='storage'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      for(const label of ['iPhone','iPad'] as const) {
        await stage(label,'storageCreate');
        await relay.restart();
        await stage(label,'storageReopen');
      }
      console.log('Both devices kept the required download, upload, draft and service original after refusing a new citation and removing only the reviewed extra.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='quote'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPad','quoteCreate');
      await stage('iPhone','quoteChange');
      await relay.restart();
      await stage('iPad','quoteRelink');
      await stage('iPhone','quoteRead');
      const cited=relay.saves.filter(s=>s.write.blocks?.some(b=>b.kind==='annotation'));
      assert.equal(cited.length,1);
      assert.equal(cited[0].receipt?.revision,2);
      console.log('Exact phrase retained until the quoted count changed. One relink, preserved note and prior source.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='evidence'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPhone','evidenceStart');
      await relay.close();
      await stage('iPhone','evidenceOffline');
      await relay.startServiceOnly();
      await stage('iPad','evidenceChange');
      await stage('iPhone','evidenceReconnect');
      await relay.restart();
      await stage('iPad','evidenceResolve');
      await stage('iPhone','evidenceResult');
      const proposed=relay.saves.filter(s=>s.write.blocks?.some(b=>b.kind==='annotation'));
      assert.equal(proposed.length,1);
      assert.equal(proposed[0].receipt?.revision,4);
      assert(!proposed[0].receipt?.review);
      console.log('Offline reference 101, sample revision 102, accepted independent edit, one resolved warning.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='catchup'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPhone','catchupStart');
      await relay.close();
      await stage('iPhone','catchupQueue');
      await relay.startServiceOnly();
      await stage('iPad','catchupRemove');
      const account=relay.saves[0].write.owner;
      const db=new Database(join(directory,'accounts.sqlite'));
      try {db.run('UPDATE owners SET generation=? WHERE id=?',randomUUID(),account)} finally {db.close()}
      await relay.restart();
      await stage('iPhone','catchupReturn');
      assert.equal(relay.saves.length,3);
      assert.equal(relay.saves[2].write.note,relay.saves[1].write.note);
      assert.equal(relay.saves[2].receipt?.revision,2);
      await stage('iPad','catchupSnapshot');
      let done:()=>void;
      const waiting=new Promise<void>(yes=>{done=yes;relay.observing=done});
      const tablet=stage('iPad','catchupObserve');
      await Promise.race([waiting,tablet]);
      relay.observing=undefined;
      await Promise.all([tablet,stage('iPhone','catchupEdit')]);
      assert.equal(relay.saves.length,4);
      assert.equal(relay.saves[3].receipt?.revision,3);
      console.log('A fresh snapshot retained the removed draft, delivered one independent edit and woke the waiting iPad.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='voice'){
    await run('iPhone',first,'testPhonePreparesVoiceQuestionWithTypedCorrection');
    await run('iPad',first,'testTabletApprovesExactVoiceAnswer');
    await run('iPhone',first,'testPhoneReceivesOneReviewedVoiceRevision');
    assert.equal(relay.voiceRequests,0);
    console.log('Two local takes, zero speech requests. Typed fallback preserved the exact question and correction. iPad approval applied one checked revision.');
  } else if(scenario==='memory'){
    await run('iPhone',first,'testPhonePinsExactPassageAndChoosesStudyLength');
    await run('iPad',first,'testTabletInspectsOriginalAndExcludesProject');
    await run('iPhone',first,'testPhoneRechecksExclusionAndForgetsWithoutDeletingNote');
    console.log('Memory controls followed the project between devices. Exclusion hid the passage and forgetting left the original intact.');
  } else if(scenario==='lecture'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPad','lectureStart');
      await relay.close();
      await stage('iPad','lectureOffline');
      await stage('iPad','lectureCold');
      await relay.startServiceOnly();
      relay.dropStudyReceipt=true;
      await stage('iPad','lectureLost');
      relay.dropStudyReceipt=false;
      await relay.restart();
      await stage('iPad','lectureResume');
      await stage('iPhone','lectureView');
      await stage('iPad','lectureReturn');
      await stage('iPad','lectureRetimed');
      await stage('iPad','lectureAligned');
      const saves=relay.school.filter(r=>r.action==='lecture'&&r.kind==='save');
      assert(saves.some(r=>r.lost)&&saves.some(r=>!r.lost));
      assert.equal(new Set(saves.map(r=>r.operation)).size,1);
      assert.deepEqual(saves[0].receipt,saves.at(-1)?.receipt);
      assert.equal(relay.school.filter(r=>r.kind==='answer').length,1);
      console.log('Silent lecture survived two disconnected launches and a lost receipt. Phone opened the prepared alert. Tablet received one missed attempt.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='practice'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPad','practiceStart');
      await relay.close();
      await stage('iPad','practiceDraft');
      await stage('iPad','practiceOffline');
      await stage('iPad','practiceCold');
      await relay.startServiceOnly();
      relay.dropStudyReceipt=true;
      await stage('iPad','practiceLost');
      relay.dropStudyReceipt=false;
      await relay.restart();
      await stage('iPad','practiceResume');
      const answers=relay.school.filter(r=>r.action==='practice'&&r.kind==='answer');
      assert(answers.some(r=>r.lost)&&answers.some(r=>!r.lost));
      assert.equal(new Set(answers.map(r=>r.operation)).size,1);
      assert.deepEqual(answers[0].receipt,answers.at(-1)?.receipt);
      await stage('iPhone','practiceView');
      await stage('iPad','practiceReturn');
      assert.equal(new Set(relay.school.filter(r=>r.kind==='answer').map(r=>r.operation)).size,2);
      assert.equal(new Set(relay.school.filter(r=>r.kind==='edit').map(r=>r.operation)).size,1);
      console.log('Last Bar retained four checks offline. One missed answer after lost receipt. Phone checked fresh arrays, corrected a card and tablet reopened the exact two attempts without altering the note.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='office'){
    const stage=(label:Device,name:string)=>run(label,label==='iPad'?first:second,'testRunOfflineStage',name);
    try{
      await stage('iPad','officeStart');
      assert(relay.testPublication);
      await stage('iPhone','officeGuest');
      await stage('iPad','officeDraft');
      await relay.restart();
      await stage('iPhone','officeRead');
      await stage('iPad','officeApprove');
      await stage('iPhone','officeDelivered');
      await stage('iPad','officeWithdraw');
      await stage('iPhone','officeEnd');
      console.log('Two signed-in local accounts tested a cited answer, owner alert, unpublished draft, approval, private delivery and withdrawal.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='assistant'){
    await run('iPhone',first,'testPhoneRequestsTomorrow');
    await run('iPad',first,'testTabletMovesOnlyReviewedWork');
    await relay.restart();
    await run('iPhone',first,'testPhoneOpensActivityAndUndoesMove');
  } else if(scenario==='paper'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPad','paperStart');
      await stage('iPhone','paperView');
      await relay.close();
      await stage('iPhone','paperPhoto');
      await stage('iPhone','paperCold');
      await relay.startServiceOnly();
      await stage('iPad','paperRename');
      relay.dropStudyReceipt=true;
      await stage('iPhone','paperLost');
      relay.dropStudyReceipt=false;
      await relay.restart();
      await stage('iPhone','paperResume');
      const calls=relay.school.filter(s=>s.action==='paper'&&s.kind==='scan');
      assert(calls.some(t=>t.lost)&&calls.some(t=>!t.lost));
      assert.equal(new Set(calls.map(t=>t.operation)).size,1);
      assert.deepEqual(calls[0].receipt,calls.at(-1)?.receipt);
      await stage('iPad','paperCheck');
      await stage('iPhone','paperReturn');
      await stage('iPad','paperFirst');
      await stage('iPhone','paperSecond');
      await stage('iPad','paperUndoOne');
      await relay.close();
      await stage('iPad','paperSketch');
      await stage('iPad','paperSketchCold');
      await relay.startServiceOnly();
      await stage('iPad','paperChoose');
      await stage('iPhone','paperTomorrow');
      const operations=(kind:string)=>new Set(relay.school.filter(t=>t.action==='paper'&&t.kind===kind).map(t=>t.operation)).size;
      assert.equal(operations('scan'),4);
      assert.equal(operations('add'),2);
      assert.equal(operations('undo'),2);
      assert.equal(operations('issue'),3);
      console.log('One comparison after a lost receipt. Two rendered scans, one new completion, selective undo, offline sketch, one chosen correction and tomorrow’s sheet.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='sourceReview'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPad','mappingCreate');
      await stage('iPhone','mappingChange');
      await stage('iPad','mappingCompare');
      await relay.restart();
      await stage('iPhone','mappingUse');
      await stage('iPad','mappingReturn');
      assert.deepEqual(relay.school.filter(t=>t.action==='tool').map(t=>t.kind),
        ['preview','remap','activate','add','preview','reject']);
      console.log('A changed source blocked activation. One corrected field kept its date and history, a single lesson was recorded and a second proposal was discarded.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='switchbook'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPad','switchbookStart');
      await stage('iPhone','switchbookView');
      await relay.close();
      await stage('iPhone','switchbookOffline');
      await stage('iPhone','switchbookCold');
      await relay.startServiceOnly();
      await stage('iPad','switchbookChange');
      await stage('iPhone','switchbookConflict');
      relay.dropStudyReceipt=true;
      await stage('iPhone','switchbookLost');
      relay.dropStudyReceipt=false;
      await relay.restart();
      await stage('iPhone','switchbookReceipt');
      const calls=relay.school.filter(s=>s.action==='tool'&&s.kind==='add');
      assert(calls.some(t=>t.lost)&&calls.some(t=>!t.lost));
      assert.equal(new Set(calls.map(t=>t.operation)).size,1);
      assert.deepEqual(calls[0].receipt,calls.at(-1)?.receipt);
      await stage('iPad','switchbookLater');
      await stage('iPhone','switchbookReverse');
      await stage('iPad','switchbookReopen');
      console.log('Rule change during an offline lesson, one reviewed retry after a lost receipt, retained later entry and compensating reversal.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='familiesOffline'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPad','familiesStart');
      await stage('iPhone','familiesView');
      await stage('iPhone','familiesRate');
      await relay.close();
      await stage('iPhone','familiesQueue');
      await stage('iPhone','familiesCold');
      await relay.startServiceOnly();
      relay.dropStudyReceipt=true;
      await stage('iPhone','familiesLost');
      relay.dropStudyReceipt=false;
      await relay.restart();
      await stage('iPhone','familiesDeliver');
      await stage('iPad','familiesInspect');
      const edits=relay.school.filter(c=>c.action==='tool'&&['correct','add'].includes(c.kind));
      const lost=edits.filter(c=>c.lost);
      assert.equal(lost.length,1);
      assert.equal(new Set(edits.map(c=>c.operation)).size,9);
      assert.deepEqual(lost[0].receipt,edits.find(c=>!c.lost&&c.operation===lost[0].operation)?.receipt);
      console.log('Nine offline changes restored together and applied once after a lost first acknowledgement.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='families'){
    const stage=(label:Device,name:string)=>run(label,first,'testRunOfflineStage',name);
    try{
      await stage('iPad','familiesStart');
      await stage('iPhone','familiesView');
      await stage('iPhone','familiesEdit');
      await relay.restart();
      await stage('iPad','familiesReopen');
      await stage('iPhone','familiesCopies');
      await stage('iPad','familiesUndo');
      await stage('iPhone','familiesConfirm');
      const applied=relay.school.filter(c=>c.action==='tool');
      for(const kind of ['preview','activate','import','reverse'])assert.equal(applied.filter(c=>c.kind===kind).length,9);
      assert.equal(new Set(applied.map(c=>c.operation)).size,applied.length);
      console.log('Nine independent note sources, activations, edited results, imported working copies and exact reversals on both Apple clients.');
    } finally {
      for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
    }
  } else if(scenario==='personal'){
    await run('iPhone',first,'testSavePersonalCopyOnPhone');
    await relay.restart();
    await run('iPad',first,'testVerifySameAccountForTabletExport');
  } else if(scenario==='removal'){
    let privateLookups=0;
    for(const initiator of ['iPad','iPhone'] as const){
      const user=initiator==='iPad'?first:await create();
      const old=initiator==='iPad'?'iPhone':'iPad';
      const stage=(label:Device,name:string)=>run(label,user,'testRunOfflineStage',name);
      try {
        await stage(initiator,'removalCreate');
        await stage(old,'removalDisconnect');
        relay.dropRemovalReceipt=initiator==='iPhone';
        await stage(initiator,'removalDelete');
        await relay.restart();
        const beforeReceipt=relay.removals.length;
        await stage(initiator,'removalReceipt');
        // One ordinary refresh and one independent private lookup per initiator.
        const receiptReads=relay.removals.slice(beforeReceipt).filter(item=>item.kind==='status');
        assert.equal(receiptReads.length,2);
        assert(receiptReads.every(item=>item.confirmed&&item.status===200&&!item.authenticated));
        privateLookups++;
        await stage(old,'removalReturn');
        const checks=relay.removals.filter(r=>r.label===initiator);
        assert.deepEqual(checks.filter(r=>r.kind==='remove').map(r=>r.status),[409,200]);
        assert.equal(checks.filter(r=>r.lost).length,initiator==='iPhone'?1:0);
        assert.equal(checks.filter(r=>r.kind==='prepare').length,3);
        assert.equal(checks.filter(r=>r.kind==='cancel'&&r.status===200).length,2);
        assert.equal(checks.filter(r=>r.kind==='review'&&r.status===200).length,3);
      } finally {
        for(const label of ['iPhone','iPad'] as const)await stage(label,'clear');
      }
    }
    assert.equal(relay.removals.filter(r=>r.kind==='deviceRemoval'&&r.confirmed).length,2);
    assert.equal(privateLookups,2);
    const confirmedReads=relay.removals.filter(r=>r.kind==='status'&&r.confirmed);
    assert(confirmedReads.every(r=>!r.authenticated));
    assert.equal(confirmedReads.length-privateLookups,3);
    console.log('Two independent removals, one lost receipt, both disconnected devices cleared after reconnection.');
  } else if(paired){
    relay.constrained=scenario==='constrained';
    let ready!:()=>void;
    const listening=new Promise<void>(yes=>{ready=yes;relay.observing=ready});
    const tablet=run('iPad',first,'testTwoDeviceLatency');
    // The first receiver must be observing before the initial edit.
    await Promise.race([listening,tablet]);
    relay.observing=undefined;
    const results=await Promise.allSettled([tablet,run('iPhone',first,'testTwoDeviceLatency')]);
    for (const item of results) if (item.status==='rejected') throw item.reason;
    assert.equal(relay.saves.length,60);
    assert.equal(new Set(relay.saves.map(s=>s.write.operation)).size,60);
    for(const [i,item] of relay.saves.entries()){
      assert.equal(item.label,i%2===0?'iPhone':'iPad');
      assert.equal(item.receipt?.revision,i+2);
      assert.equal(item.write.text,('Reading '+(i+2)+' ').padEnd(2000,'x'));
      assert.equal(item.write.note,relay.saves[0].write.note);
    }
    for (const label of ['iPhone','iPad'] as const) {
      const tx=relay.transfers.filter(t=>t.label===label);
      for (const action of ['save','watchChanges','read']) {
        const samples=tx.filter(t=>t.action===action);
        if(action==='save')assert.equal(samples.length,30);
        else assert(samples.length>=30);
        console.log(label,scenario,action,samples.length,'JSON up',samples.reduce((a,b)=>a+b.up,0),'down',samples.reduce((a,b)=>a+b.down,0));
      }
    }
  } else if(scenario==='scale'){
    await run('iPhone',first,'testLargeWorkspaceOnDevice');
    await relay.restart();
    await run('iPad',first,'testLargeWorkspaceOnDevice');
    assert.equal(new Set(relay.saves.map(s=>s.write.operation)).size,60);
    assert.equal(relay.saves.filter(s=>s.receipt).length,60);
    assert.equal(relay.saves.at(-1)?.receipt?.revision,160);
  } else if(scenario==='help'){
    relay.failStatus=true;
    relay.faults.set('iPhone','before');
    let answered=false;
    relay.afterHelpReceipt=async body=>{
      assert(/^One save is still waiting\.\n\nCarry build \d+\niOS \d+\nDevice save confirmed\nWaiting for sync: 1\nPaused changes: 0\nRetried changes: 0\nOldest attempt: Under 15 minutes\nWaiting after connection: 1\nLast connection unavailable$/.test(body));
      const db=new Database(join(directory,'accounts.sqlite'));
      try{
        const rows=db.all<{id:string;body:string}>('SELECT id,body FROM support_requests');
        assert.equal(rows.length,1);
        assert(rows[0].body===body);
        answerReport(db,rows[0].id,'Reconnect and retry your waiting change.');
      }finally{db.close()}
      await relay.restart();
      relay.faults.delete('iPhone');
      answered=true;
    };
    await run('iPhone',first,'testSupportReceiptAfterServiceInterruption');
    assert(answered);
    assert.equal(relay.help.filter(v=>v.sent).length,1);
    assert.equal(relay.help.filter(v=>v.sent&&v.ok&&v.lost).length,1);
    assert.equal(relay.help.filter(v=>v.action==='support'&&!v.sent&&v.ok).length,1);
    assert(relay.help.some(v=>v.action==='serviceStatus'&&!v.ok));
    assert(relay.help.some(v=>v.action==='serviceStatus'&&v.ok));
    assert(relay.help.every(v=>!v.authenticated));
    assert(relay.saves.some(v=>v.fault==='before'&&!v.receipt));
    assert.equal(relay.saves.filter(v=>v.receipt).length,1);
    assert.equal(new Set(relay.saves.map(v=>v.write.operation)).size,1);
    await run('iPad',first,'testSupportStaysPrivateAndTheNoteArrives');
    console.log('One anonymous report, one private reply, one accepted save. No support content on the other device.');
  } else if(scenario==='region'){
    await run('iPhone',first,'testSetRegionDuringDraft');
    await relay.restart();
    await run('iPad',first,'testTabletReceivesRegionAndProtectsStaleEdit');
    await run('iPhone',first,'testPhoneReceivesRightToLeftRegion');
  } else {throw Error('Choose an Apple recovery scenario.');}
  await run('iPad',second,'testSecondAccountHasNoWorkspaceData');
  assert.deepEqual(relay.errors,[]);
  assert.equal(relay.options.length,scenario==='removal'?11:scenario==='calendar'?5:paired||['windows','focusReturn','spareAnswer','offline','uploads','releaseUpload','families','familiesOffline','switchbook','sourceReview','paper','office','practice','lecture','catchup','evidence','quote','storage','help','scale'].includes(scenario)?3:4);
  assert(relay.options.every(item=>item.status===200&&item.identity==='development'));
  if(scenario==='notes') console.log('One accepted revision after lost reply and service restart. Both original drafts preserved.');
} finally {await relay.close();rmSync(directory,{recursive:true,force:true});}
