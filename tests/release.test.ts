import {test} from 'node:test';
import assert from 'node:assert/strict';
import {checkRelease,nativeMethods,requireSuite} from '../scripts/release-policy.ts';

const origin='https://notebook.example';
const sha256='a'.repeat(64);
const native={id:'app.carrynotes.workspace.dev',build:1,version:'0.2',schema:1,origin,scheme:'carrynotes-dev',debug:true,sha256};
const tests={passed:1,failed:0,skipped:0};
const plan={environment:'integration',identity:'workos',origin,callback:origin+'/auth/callback',
  service:{version:'0.2.0',schema:1,sha256},apple:native,
  checks:{iPhone:tests,iPad:tests,web:tests,service:tests}};

test('a verified integration package and a separately identified release are distinct',()=>{
  assert.deepEqual(checkRelease(plan),plan);
  const live={...native,id:'app.carrynotes.workspace',scheme:'carrynotes',debug:false};
  assert.equal(checkRelease({...plan,environment:'release',apple:live}).environment,'release');
  for(const change of [
    {environment:'release'},{identity:'development'},{origin:'http://127.0.0.1:3000'},
    {callback:origin+'/wrong'},{callback:'https://another.example/auth/callback'},
    {service:{...plan.service,schema:2}},{apple:{...native,version:'2.3'}},
    {apple:{...native,scheme:'carrynotes'}},{apple:{...native,id:'another.id'}},
    {apple:{...native,origin:'https://different.example'}},{apple:{...native,schema:2}},
  ]) assert.throws(()=>checkRelease({...plan,...change}));
});

test('failures, missing suites, skipped checks and extra private fields block the report',()=>{
  for (const suite of Object.keys(plan.checks)) {
    for (const evidence of [undefined,{...tests,failed:1},{...tests,passed:0},{...tests,skipped:1}])
      assert.throws(()=>checkRelease({...plan,checks:{...plan.checks,[suite]:evidence}}));
  }
  assert.throws(()=>checkRelease({...plan,operatorToken:'fixture'}));
  assert.throws(()=>checkRelease({...plan,apple:{...native,localPath:'fixture'}}));
});

test('passing a single native test or repeating it cannot replace the complete suite',()=>{
  const expected=['Paper/testZoom','Paper/testRestore'];
  requireSuite(expected,[...expected].reverse());
  for(const incomplete of [[],[expected[0]],[expected[0],expected[0]],['Other/testZoom',expected[1]],[...expected,'Extra/test']]) {
    assert.throws(()=>requireSuite(expected,incomplete),/entire native test suite/);
  }
  assert.throws(()=>requireSuite([],[]));
});

test('the release inventory counts every main-actor XCTest and keeps reporting omissions',()=>{
  const names=nativeMethods(`
    func testPlain() throws {}
    @MainActor func testPaste() throws {}
    @MainActor
    func testFigure() async throws {}
    // func testExample() {}
    func testHelper(_ value:Int) {}
    func value() {}
  `);
  assert.deepEqual(names,['testPlain','testPaste','testFigure']);
  assert.throws(()=>requireSuite(names,['testPlain','testFigure']),/entire native test suite/);
});

