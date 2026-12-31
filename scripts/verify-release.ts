import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {existsSync,lstatSync,readFileSync,readdirSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {parseArgs} from 'node:util';
import {strict as assert} from 'node:assert';
import {sources} from './service-inputs.ts';
import {checkConfiguration,checkRelease,nativeMethods,requireSuite} from './release-policy.ts';

const args=parseArgs({options:{
  apple:{type:'string'},service:{type:'string'},output:{type:'string'},
  iPhone:{type:'string'},iPad:{type:'string'},
}}).values;

function required(value:string|undefined,name:string) {
  if(!value) throw new Error('Missing '+name+'.');
  return value;
}
function run(command:string,argv:string[]) {
  return execFileSync(command,argv,{encoding:'utf8',stdio:['ignore','pipe','pipe'],maxBuffer:16_000_000});
}
function digest(files:string[],base:string) {
  const hash=createHash('sha256');
  for (const path of files) {
    const file=join(base,path);
    assert(lstatSync(file).isFile(),'Expected regular artifact files.');
    const bytes=readFileSync(file);
    hash.update(path).update('\0').update(String(bytes.length)).update('\0').update(bytes);
  }
  return hash.digest('hex');
}
function serviceArtifact() {
  const dir=required(args.service,'--service');
  const manifest=JSON.parse(readFileSync(join(dir,'service-manifest.json'),'utf8'));
  assert.deepEqual(manifest.sources,sources,'Unexpected service inputs.');
  assert.equal(manifest.sha256,digest(sources,dir),'Modified service package.');
  assert.equal(manifest.sha256,digest(sources,'.'),'Package and workspace differ.');
  assert.equal(manifest.version,JSON.parse(readFileSync('package.json','utf8')).version);
  assert(existsSync(join(dir,'.next','BUILD_ID')),'Build the isolated service package first.');
  return {version:manifest.version,sha256:manifest.sha256,schema:manifest.schema};
}
function appleArtifact() {
  const dir=required(args.apple,'--apple');
  run('codesign',['--verify','--strict','--deep',dir]);
  const info=JSON.parse(run('plutil',['-convert','json','-o','-',join(dir,'Info.plist')]));
  assert.deepEqual(info.CFBundleURLTypes.map((type:{CFBundleURLSchemes:string[]})=>type.CFBundleURLSchemes),[[info.CarryCallback]]);
  assert.deepEqual(info.UIDeviceFamily,[1,2]);
  assert.equal(info.DTPlatformName,'iphoneos');
  const entitlements=run('codesign',['-d','--entitlements',':-',dir]);
  assert(entitlements.includes('<key>application-identifier</key>'),'Expected an Apple development or distribution identity.');
  const files=readdirSync(dir,{recursive:true,encoding:'utf8'}).filter(path=>!lstatSync(join(dir,path)).isDirectory()).sort();
  return {id:info.CFBundleIdentifier,version:info.CFBundleShortVersionString,build:Number(info.CFBundleVersion),
    schema:info.CarrySchema,origin:info.CarryOrigin,scheme:info.CarryCallback,sha256:digest(files,dir),
    debug:/<key>get-task-allow<\/key>\s*<true\s*\/>/.test(entitlements)};
}
// Each test source should define a single XCTestCase class.
function nativeCases(directory:string) {
  const ext='.swift';
  return readdirSync(directory,{recursive:true,encoding:'utf8'}).filter(file=>file.endsWith(ext)).flatMap(file=>{
    const source=readFileSync(join(directory,file),'utf8');
    const pattern=/\bclass\s+(\w+)\s*:\s*XCTestCase\b/g;
    const classes=[...source.matchAll(pattern)];
    const cases=nativeMethods(source);
    if(!cases.length) return [];
    assert(classes.length===1,'Expected one test class per native suite file.');
    return cases.map(name=>classes[0][1]+'/'+name);
  });
}

interface TestNode {nodeType:string; nodeIdentifier?:string; children?:TestNode[]}
function caseNames(node:TestNode):string[] {
  if(node.nodeType==='Test Case') return [required(node.nodeIdentifier,'case identifier').replace(/\(\)$/,'')];
  return (node.children??[]).flatMap(caseNames);
}

function appleTests(path:string|undefined,device:string) {
  const result=JSON.parse(run('xcrun',['xcresulttool','get','test-results','summary','--path',required(path,'--'+device)]));
  assert.equal(result.result,'Passed',device+' test suite failed. Inspect its Xcode result bundle.');
  assert.equal(result.passedTests,result.totalTestCount,device+' test run has incomplete results.');
  assert(result.devicesAndConfigurations?.some((v:{device:{modelName:string}})=>v.device.modelName.startsWith(device)),
    'Wrong '+device+' test result.');
  const details=JSON.parse(run('xcrun',['xcresulttool','get','test-results','tests','--path',required(path,'--'+device)]));
  const cases=details.testNodes.flatMap(caseNames);
  requireSuite([...nativeCases('apple/CarryTests'),...nativeCases('apple/CarryUITests')],cases);
  assert.equal(cases.length,result.passedTests,device+' case list differs from its pass count.');
  return {passed:result.passedTests,skipped:result.skippedTests,failed:result.failedTests};
}
function localChecks() {
  run(process.execPath,['scripts/write-contracts.ts']);
  run(process.execPath,['scripts/check-build.ts']);
  run(process.execPath,['node_modules/typescript/bin/tsc','--noEmit']);
  const files=readdirSync('tests').filter(f=>f.endsWith('.test.ts')).map(f=>join('tests',f));
  const tap=run(process.execPath,['--test','--test-reporter=tap',...files]);
  const field=(key:string)=>Number(tap.match(new RegExp('^# '+key+' (\\d+)$','m'))?.[1]);
  const service={passed:field('pass'),failed:field('fail')+field('cancelled'),skipped:field('skipped')+field('todo')};
  const results=JSON.parse(run(process.execPath,['node_modules/@playwright/test/cli.js','test','--reporter=json']));
  const web={passed:results.stats.expected,failed:results.stats.unexpected+results.stats.flaky,skipped:results.stats.skipped};
  return {web,service};
}

try {
  const output=required(args.output,'--output');
  assert(!existsSync(output),'Choose a new report file.');
  const service=serviceArtifact(),apple=appleArtifact();
  const config=checkConfiguration({environment:process.env.CARRY_APP_ENV,identity:process.env.CARRY_IDENTITY,
    origin:process.env.CARRY_ORIGIN,callback:process.env.CARRY_WORKOS_CALLBACK,service,apple});
  const iPhone=appleTests(args.iPhone,'iPhone'),iPad=appleTests(args.iPad,'iPad');
  const checks={iPhone,iPad,...localChecks()};
  const report=checkRelease({...config,checks});
  const tools={node:process.version,xcode:run('xcodebuild',['-version']).trim()};
  writeFileSync(output,JSON.stringify({...report,tools},null,2)+'\n',{flag:'wx',mode:0o600});
  console.log('Verified signed Apple build, service inputs and local suites. No deployment performed.');
} catch(error) {
  const child=error as {status?:number};
  console.error('Build report blocked.',child.status!=null?'A build, signing or test command failed.':
    (error instanceof Error?error.message.split('\n')[0]:'Check the configured inputs.'));
  process.exitCode=1;
}
