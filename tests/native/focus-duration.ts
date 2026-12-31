// Wall-clock check. Run separately from the fast suite. Each process exits
// before the host schedules the next measurement on a monotonic clock.
import {checkApp,dedicated} from './apple-simulators.ts';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import {join,resolve} from 'node:path';
import {setTimeout as wait} from 'node:timers/promises';

const app=resolve(process.env.CARRY_RECOVERY_PRODUCTS||'','Carry.app');
checkApp(app,'isolated');
const target=process.env.CARRY_RECOVERY_PAD;
dedicated(target,'iPad');
const dev=join(process.env.DEVELOPER_DIR!,'Platforms/iPhoneSimulator.platform/Developer');
const run=randomUUID();
let zero=0;
async function measure(stage:string,offset=0) {
  if(offset)await wait(Math.max(0,zero+offset-performance.now()));
  const begin=performance.now();
  const line=execFileSync('xcrun',['simctl','spawn',target!,join(dev,'Library/Xcode/Agents/xctest'),
    '-XCTest','CarryRecoveryTests.FocusDurationTests/testMeasureIntervalAfterExit',join(app,'PlugIns/CarryRecoveryTests.xctest')],{
    encoding:'utf8',timeout:20000,env:{NODE_ENV:'test',PATH:process.env.PATH,HOME:process.env.HOME,DEVELOPER_DIR:process.env.DEVELOPER_DIR,
      SIMCTL_CHILD_CARRY_TIMER_RUN:run,SIMCTL_CHILD_CARRY_TIMER_STAGE:stage,
      SIMCTL_CHILD_DYLD_LIBRARY_PATH:app+':'+dev+'/usr/lib',
      SIMCTL_CHILD_DYLD_FRAMEWORK_PATH:app+'/Frameworks:'+dev+'/Library/Frameworks:'+dev+'/Library/PrivateFrameworks',
    }});
  const end=performance.now();
  const data=line.match(/CARRY_CYCLE (\d+) (\d+) (\d+) (\d+:\d+)/);
  assert(data,'No measurement recorded');
  const middle=(begin+end)/2;
  if(stage==='start')zero=middle;
  const measured=Number(data[2]),expected=middle-zero,drift=measured-expected;
  console.log(stage,'elapsed (ms)',measured,'interval (ms)',Number(data[3]),'clock',data[4],
    'host midpoint difference (ms)',Math.round(drift),'process window (ms)',Math.ceil(end-begin));
  assert(Math.abs(drift)<2000);
  if(stage==='start')assert.equal(data[4],'25:00');
  if(stage==='before')assert(Math.abs(Number(data[3])-1490000)<2000);
  if(stage==='break')assert.equal(data[4],'01:00');
}
await measure('start');
await measure('middle',600000);
await measure('before',1490000);
await measure('break',1501000);
await measure('finish',1563000);
await measure('reopen');
console.log('One complete work and long break cycle passed across six processes.');
