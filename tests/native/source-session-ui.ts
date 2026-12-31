// Only the isolated Carry Test pair uses this loopback service. The simulated
// worker executes the same preparation program as the private runner. This
// exercise cannot establish a real connector grant, charge or wake.
import {strict as assert} from 'node:assert';
import {randomUUID} from 'node:crypto';
import {join} from 'node:path';
import {Database} from '../../lib/carry/database.ts';
import {allowPreparations} from '../../lib/carry/preparation-store.ts';
import {dispatchSession,simulatedPlanner} from '../../scripts/dispatch-session.ts';
import {runLedger,type Ledger} from '../../scripts/worker-ledger.ts';
import {isolatedUI} from './isolated-ui.ts';

const goal='Check the West response count';
const stages=[
  ['iPhone','testCreateOnPhone'],
  ['iPad','testAuthorizeFieldPreparation'],
  ['iPad','testRequestFieldPreparation'],
  ['iPhone','testCheckStaleFieldPlan'],
  ['iPhone','testLinkRevisedFieldPassage'],
  ['iPad','testInspectEarlierFieldPassage'],
  ['iPad','testReplaceFieldSession'],
  ['iPhone','testKeepRevisedFieldSession'],
  ['iPad','testReopenFieldSessionFromResults'],
] as const;
await isolatedUI(stages,account=>{
  const library=account.library!;
  assert.equal(account.notes.length,1);
  assert.equal(account.notes[0].revision,1);
  assert.equal(account.notes[0].blocks[0].text,'The first reading was clear.');
  assert.equal(library.box?.length,1);
  const link=library.box![0];
  assert(link.sample&&link.account==='field'&&!link.folder&&link.purpose==='Verify responses');
  assert.equal(link.revision,'102');
  assert.equal(library.files?.length,1);
  assert.equal(library.files![0].file,link.file);
  assert.equal(library.files![0].versions,2);
  const jobs=library.schedule!.jobs;
  assert.equal(jobs.length,2);
  const [kept,blocked]=jobs;
  assert.equal(blocked.state,'blocked');
  assert(!blocked.plan&&!blocked.choice&&!blocked.retryable);
  assert.equal(blocked.revision,'101');
  assert.equal(kept.state,'finished');
  assert.equal(kept.choice,'keep');
  assert.equal(kept.plan?.source.revision,'102');
  assert.equal(kept.plan?.source.file,link.file);
  assert.equal(kept.plan?.quote,'Yes · West · 38');
  assert(!kept.plan?.deadline&&kept.plan?.caution);
  assert.equal(library.calendar?.length??0,0);
  for(const job of jobs){
    assert.equal(job.space,link.space);
    assert.equal(job.outcome,goal);
    assert.equal(job.minutes,30);
    assert.equal(job.requestedBy,'iPad');
    assert.equal(job.mode,'simulation');
    assert.equal(job.provider,'box-sample');
    assert.equal(job.attempts.length,1);
    assert.equal(job.attempts[0].reads,1);
    assert(job.attempts[0].checkpointAt);
  }
  const tasks=account.spaces.find(s=>s.id===link.space)!.organization!.tasks;
  assert.equal(tasks.length,1);
  assert.equal(tasks[0].title,'Confirm West total');
  assert.equal(tasks[0].due,undefined);
  assert(!tasks[0].done);
  const start='Yes · West · '.length;
  assert.deepEqual(tasks[0].source,{file:link.file,revision:'102',part:1,start,end:start+2});
  return 'Simulated Box 101 → 102. Two closed-app local preparations. Old plan held, exact revised cell linked, fresh plan kept on phone and reopened on tablet. No deadline or external copy.';
},{
  beforeStage:{
    testCheckStaleFieldPlan(account){
      const link=account.library!.box![0];
      assert(link.sample&&link.account==='field');
      if(link.scenario==='revised')return [];
      assert.equal(link.scenario,'original');
      const first=account.library!.schedule!.jobs[0];
      assert.equal(first.state,'review');
      assert.equal(first.plan?.quote,'West · 40 · Yes');
      return [{action:'box',owner:account.owner,space:link.space,operation:randomUUID(),
        command:{kind:'simulate',connection:link.id,scenario:'revised'}}];
    },
  },
  async afterStage(method,directory) {
    const db=new Database(join(directory,'accounts.sqlite'));
    try {
      const owners=db.all<{id:string;identity:string}>('SELECT id,identity FROM owners');
      assert.equal(owners.length,1);
      assert.equal(owners[0].identity,'development');
      const owner=owners[0].id;
      const limits={slots:1,perWorkerCents:5,totalCents:5,until:Date.now()+3_600_000};
      if(method==='testCreateOnPhone'){
        allowPreparations(db,owner,{mode:'simulation',ceilingCents:5,until:limits.until});
      }
      const states=()=>db.all<{state:string}>('SELECT state FROM preparations WHERE owner=? ORDER BY rowid',owner).map(r=>r.state);
      if(method==='testRequestFieldPreparation'||method==='testReplaceFieldSession') {
        const first=method==='testRequestFieldPreparation';
        assert.deepEqual(states(),first?['waiting']:['blocked','waiting']);
        const ledger:Ledger=async c=>runLedger(db,c);
        const worker=simulatedPlanner(directory);
        assert.equal(await dispatchSession(ledger,owner,limits,worker),'review');
        assert.equal(await dispatchSession(ledger,owner,limits,worker),'idle');
        assert.deepEqual(states(),first?['review']:['blocked','review']);
      }
      if(method==='testCheckStaleFieldPlan'||method==='testLinkRevisedFieldPassage'||method==='testInspectEarlierFieldPassage'){
        assert.deepEqual(states(),['blocked']);
      }
      assert.equal(db.one<{n:number}>('SELECT count(*) n FROM box_sample_items WHERE owner=?',owner)?.n,0);
    } finally {db.close()}
  },
});
