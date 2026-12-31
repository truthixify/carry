import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {existsSync,lstatSync,realpathSync} from 'node:fs';
import {join,resolve} from 'node:path';

export type AppleTarget='iPhone'|'iPad';
export const mainID='app.carrynotes.workspace.dev';
export const testID='app.carrynotes.workspace.test';
export const handoffRunner='app.carrynotes.workspace.handoff.xctrunner';
export const loopback='http://127.0.0.1:42773';

export function sim(...args:string[]) {
  return execFileSync('xcrun',['simctl',...args],{encoding:'utf8',stdio:['ignore','pipe','pipe']}).trim();
}
export function dedicated(id:string|undefined,label:AppleTarget):asserts id is string {
  assert(id,'Choose the dedicated '+label+' simulator.');
  const devices=Object.values(JSON.parse(sim('list','devices','--json','booted')).devices)
    .flat() as {udid:string;name:string}[];
  assert.equal(devices.find(d=>d.udid===id)?.name,label==='iPad'?'Carry Product iPad':'Carry Product Phone');
}
function plist(file:string) {
  return JSON.parse(execFileSync('plutil',['-convert','json','-o','-',file],{encoding:'utf8'}));
}

export function checkIdentity(info:Record<string,unknown>,kind:'main'|'isolated',origin?:string) {
  const isolated=kind==='isolated';
  const bundle=isolated?testID:mainID;
  const scheme=isolated?'carrynotes-test':'carrynotes-dev';
  assert.equal(info.CFBundleIdentifier,bundle);
  assert.equal(info.CFBundleDisplayName,isolated?'Carry Test':'Carry');
  assert.equal(info.CarryCallback,scheme);
  assert.deepEqual(info.CFBundleURLTypes,[{CFBundleURLName:bundle,CFBundleURLSchemes:[scheme]}]);
  assert.equal(info.DTPlatformName,'iphonesimulator');
  if(!isolated) assert(origin&&new URL(origin).origin===origin&&origin.startsWith('https://'));
  assert.equal(info.CarryOrigin,isolated?loopback:origin);
  const build=Number(info.CFBundleVersion);
  assert(Number.isInteger(build)&&build>0,'The simulator build needs a version number.');
  return build;
}

export function checkApp(app:string,kind:'main'|'isolated',origin?:string) {
  return checkIdentity(plist(join(app,'Info.plist')),kind,origin);
}
export function isolatedRun(source:string) {
  assert(source?.endsWith('.xctestrun'),'Supply a Carry Test .xctestrun for the local service.');
  const target=plist(source).CarryHandoffTests;
  assert.equal(target?.TestHostBundleIdentifier,handoffRunner);
  assert.equal(target.UITargetAppPath,'__TESTROOT__/Debug-iphonesimulator/Carry.app');
  assert.equal(target.TestHostPath,'__TESTROOT__/Debug-iphonesimulator/CarryHandoffTests-Runner.app');
  const app=resolve(source,'..','Debug-iphonesimulator','Carry.app');
  return checkApp(app,'isolated');
}

export function runKey(run:string) {
  assert(/^recovery-[A-Za-z0-9]{6}$/.test(run)&&run.length===15,'Invalid Carry Test run.');
  return run;
}

// A different folder and Keychain entry for every independent recovery
// sequence, with one stable app across launches, upgrades and account changes.
export function container(id:string,bundle:typeof testID|typeof handoffRunner) {
  if(!sim('listapps',id).includes('"'+bundle+'"'))return;
  if(bundle===testID)checkApp(sim('get_app_container',id,bundle,'app'),'isolated');
  const root=realpathSync(sim('get_app_container',id,bundle,'data'));
  assert(root.includes('/CoreSimulator/Devices/'+id+'/data/Containers/Data/Application/'));
  return root;
}
export function store(id:string,run:string) {
  const root=container(id,testID);
  if(!root)return;
  const path=join(root,'Library','Application Support','Carry','Runs',runKey(run));
  let parent=path;
  while(!lstatSync(parent,{throwIfNoEntry:false}))parent=resolve(parent,'..');
  assert.equal(realpathSync(parent),parent);
  return path;
}
export function freshStore(id:string,run:string) {
  const path=store(id,run);
  assert(!path||!existsSync(path),'This Carry Test run already has data. Start a new run or resume the saved one.');
}
