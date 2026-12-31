// A fresh local Carry Test identity and an invented Box sample. Seed only
// the review queue. The apps must make, schedule, transfer and finish work.
import {strict as assert} from 'node:assert';
import {randomUUID as id} from 'node:crypto';
import {join} from 'node:path';
import {Database} from '../../lib/carry/database.ts';
import {allowPreparations} from '../../lib/carry/preparation-store.ts';
import {dispatchSession,simulatedPlanner} from '../../scripts/dispatch-session.ts';
import {runLedger} from '../../scripts/worker-ledger.ts';
import {isolatedUI} from './isolated-ui.ts';
import type {Account} from '../../lib/carry/contract.ts';

const goal='Check the West response count';
const stages=[
  ['iPhone','testMakeTaskFromKeptSession'],
  ['iPad','testScheduleKeptTaskAndOfferFocus'],
  ['iPhone','testFinishKeptFocusWithOriginalPassage'],
  ['iPad','testReopenKeptTaskHistory'],
] as const;
function reviewed(account:Account) {
  assert.equal(account.notes.length,1);
  const [note]=account.notes,[space]=account.spaces;
  assert.equal(note.revision,1);
  assert.equal(note.space,space.id);
  const [job]=account.library!.schedule!.jobs;
  assert.equal(job.choice,'keep');
  assert.equal(job.state,'finished');
  assert.equal(job.plan?.quote,'West · 40 · Yes');
  assert.equal(job.attempts.length,1);
  assert.equal(space.organization?.tasks.length,1);
  const task=space.organization!.tasks[0];
  assert.deepEqual(task,{id:job.task,source:job.plan!.source,title:goal,note:note.id,done:false});
  return {task,job,note};
}
await isolatedUI(stages,account=>{
  const {task,job,note}=reviewed(account);
  const calendar=account.library!.calendar!,focus=account.library!.focus!;
  assert.equal(calendar.length,1);
  assert.equal(calendar[0].id,task.id);
  assert.deepEqual(calendar[0].history,[]);
  const value=calendar[0].segments[0].value;
  assert.equal(value.note,note.id);
  assert.equal(value.goal,goal);
  assert.equal(value.minutes,job.minutes);
  assert.equal(value.estimate,job.minutes);
  assert.equal(value.due,undefined);
  assert.deepEqual(value.reminders,[]);
  assert.equal(focus.length,1);
  const [timer]=focus;
  assert.equal(timer.phase,'finished');
  assert.equal(timer.program.work,job.minutes);
  assert.equal(timer.program.note,note.id);
  assert.equal(timer.program.goal,goal);
  assert.equal(timer.program.entry,task.id);
  assert.deepEqual(timer.source,job.plan!.source);
  const logs=timer.log.filter(e=>['start','offer','accept','finish'].includes(e.kind));
  assert.deepEqual(logs.map(e=>e.kind),['start','offer','accept','finish']);
  assert.notEqual(logs[0].device,logs[2].device);
  assert.equal(logs[2].device,logs[3].device);
  return 'Kept sample plan became one dated work period with no due date. Tablet transferred the timer, phone finished it, tablet reopened the original passage. Task still open.';
},{
  initialNotes(owner){
    const space=id();
    return [
      {action:'space',operation:id(),owner,space,title:'Field class'},
      {action:'save',operation:id(),owner,space,block:id(),note:id(),base:0,title:'Riverside notes',text:'The first reading was clear.'},
      {action:'box',operation:id(),owner,space,command:{kind:'connect',account:'field',purpose:'Check the count',exportCopies:false}},
    ];
  },
  async initialWork(directory,account,apply){
    const {owner}=account,[link]=account.library!.box!;
    assert(link.sample&&link.revision==='101'&&!link.folder);
    const db=new Database(join(directory,'accounts.sqlite'));
    try{
      const limits={slots:1,totalCents:5,perWorkerCents:5,until:Date.now()+3600000};
      allowPreparations(db,owner,{mode:'simulation',ceilingCents:5,until:limits.until});
      const policy=(await apply({action:'read'})).library!.schedule!;
      const prepare=(command:object)=>apply({action:'prepareSession',owner,operation:id(),command});
      const ready=await prepare({kind:'permission',version:policy.version,enabled:true});
      const queued=await prepare({kind:'schedule',policy:ready.library!.schedule!.version,space:link.space,
        file:link.file,revision:link.revision,minutes:35,outcome:goal,zone:'UTC',runAt:0});
      assert.equal(queued.library!.schedule!.jobs[0].state,'waiting');
      assert.equal(await dispatchSession(async c=>runLedger(db,c),owner,limits,simulatedPlanner(directory)),'review');
      const open=await apply({action:'read'});
      assert.equal(open.library!.schedule!.jobs[0].plan?.quote,'West · 40 · Yes');
      assert(!open.spaces[0].organization?.tasks.length&&!open.library?.calendar?.length&&!open.library?.focus?.length);
    } finally {db.close()}
  },
  beforeStage:{
    testScheduleKeptTaskAndOfferFocus(account) {
      reviewed(account);
      if(!account.library?.calendar?.length)assert(!account.library?.focus?.length);
      return [];
    },
    testFinishKeptFocusWithOriginalPassage(account) {
      const {task}=reviewed(account);
      assert.equal(account.library!.focus![0].program.entry,task.id);
      return [];
    },
    testReopenKeptTaskHistory(account){
      reviewed(account);
      assert.equal(account.library!.focus![0].phase,'finished');
      return [];
    },
  },
});
