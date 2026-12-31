import { strict as assert } from 'node:assert';
import { spawn } from 'node:child_process';
import { createWriteStream, mkdirSync, mkdtempSync, realpathSync, unlinkSync } from 'node:fs';
import { basename, join, resolve } from 'node:path';
import { randomBytes, randomUUID } from 'node:crypto';
import { createInterface } from 'node:readline';
import { checkApp, dedicated, isolatedRun, runKey, sim, testID } from './apple-simulators.ts';

export type Credentials = { handle:string; password:string };
export const sampleUser = ():Credentials => ({
  handle:'river-'+randomBytes(6).toString('hex'), password:randomBytes(16).toString('hex'),
});

// XCTest can print prefixes of secure input. Match the activity, including
// truncated input, instead of trying to match a complete test password.
export function testLogLine(line:string) {
  return line.replace(/^(\s*t =\s*[\d.]+s\s+Type)\s+.*$/,'$1 [redacted]')
    .replace(/\b(CARRY_HANDOFF_(?:PASS|USER))\s*[:=].*$/,'$1 [redacted]');
}

function command(bin:string,args:string[],input='',log?:string) {
  return new Promise<string>((ok,fail)=>{
    const child = spawn(bin,args);
    const output = log && createWriteStream(log,{mode:0o600});
    let text='';
    for (const stream of [child.stdout,child.stderr]) {
      // Read complete lines, so a split across stream chunks cannot expose input.
      createInterface({input:stream,crlfDelay:Infinity}).on('line',line=>{
        const value=(output ? testLogLine(line) : line)+'\n';
        if(output) output.write(value);
        text=(text+value).slice(-32_768);
      });
    }
    child.once('error',fail);
    child.once('close',code=>{
      if (output) output.end();
      if(code===0) ok(text);
      else fail(new Error(bin+' failed. Check '+(log ?? 'device configuration')+'.'));
    });
    child.stdin.end(input);
  });
}

export class Devices {
  readonly directory:string;
  user:Credentials=sampleUser();
  private phone=process.env.CARRY_RECOVERY_PHONE!;
  private pad=process.env.CARRY_RECOVERY_PAD!;
  private source:string;

  constructor(source=process.env.CARRY_RECOVERY_XCTESTRUN!,resume?:string) {
    this.source=source;
    mkdirSync('tmp',{recursive:true});
    this.directory=resume?resolve('tmp',runKey(resume)):mkdtempSync(resolve('tmp','recovery-'));
    assert.equal(realpathSync(this.directory),this.directory);
  }

  get run() { return runKey(basename(this.directory)); }

  async checkApple(targets: ('iPhone'|'iPad')[]) {
    for(const label of targets)dedicated(label==='iPhone'?this.phone:this.pad,label);
    return isolatedRun(this.source);
  }

  async verifyInstalledPhone() {
    const expected=await this.checkApple(['iPhone']);
    const app=sim('get_app_container',this.phone,testID,'app');
    assert.equal(checkApp(app,'isolated'),expected,'The simulator did not install the requested Carry Test version.');
  }

  async check() {
    await this.checkApple(['iPhone','iPad']);
  }

  private credentials() {
    assert.match(this.user.handle,/^river-[0-9a-f]{12}$/);
    assert.match(this.user.password,/^[0-9a-f]{32}$/);
    return JSON.stringify({CARRY_TEST_RUN:this.run,CARRY_HANDOFF_USER:this.user.handle,CARRY_HANDOFF_PASS:this.user.password});
  }

  async apple(device:'iPhone'|'iPad',method:string,suite:'StudyHandoff'|'HandoffTests'='HandoffTests') {
    await this.checkApple([device]);
    assert.match(method,/^test[A-Za-z0-9]+$/);
    const run=join(this.source,'..',randomUUID()+'.xctestrun');
    const log=join(this.directory,device+'-'+method+'.log');
    // The generated file stays next to the products because Xcode resolves paths from it.
    await command('python3',['-c',[
      'import json,os,plistlib,sys',
      'os.umask(0o077)',
      'spec=plistlib.load(open(sys.argv[1],"rb"))',
      'spec["CarryHandoffTests"]["EnvironmentVariables"].update(json.load(sys.stdin))',
      'with open(sys.argv[2],"xb") as f: plistlib.dump(spec,f)',
    ].join('\n'),this.source,run],suite==='StudyHandoff'?JSON.stringify({CARRY_TEST_RUN:this.run}):this.credentials());
    try {
      const result = await command('xcodebuild',['test-without-building','-xctestrun',run,
        '-destination','platform=iOS Simulator,id='+(device==='iPad'?this.pad:this.phone),
        '-only-testing:CarryHandoffTests/'+suite+'/'+method,'-parallel-testing-enabled','NO',
        '-enableCodeCoverage','NO','-collect-test-diagnostics','never'], '',log);
      assert(result.includes(method+"]' passed") && result.includes('TEST EXECUTE SUCCEEDED'), 'Check '+log);
    } finally { unlinkSync(run); }
    console.log(device,method,'passed');
  }
}
