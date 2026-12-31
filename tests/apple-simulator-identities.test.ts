import assert from 'node:assert/strict';
import test from 'node:test';
import {checkIdentity,loopback,mainID,runKey,testID} from './native/apple-simulators.ts';

const origin='https://carry.example.test';
const plist=(id:string,title:string,scheme:string,server:string)=>({
  CFBundleDisplayName:title,CFBundleIdentifier:id,DTPlatformName:'iphonesimulator',CarryOrigin:server,
  CFBundleVersion:'24',CarryCallback:scheme,CFBundleURLTypes:[{CFBundleURLName:id,CFBundleURLSchemes:[scheme]}],
});
const main=plist(mainID,'Carry','carrynotes-dev',origin);
const isolated=plist(testID,'Carry Test','carrynotes-test',loopback);

test('regular Carry alone receives the hosted callback and keeps one ID across builds',()=>{
  assert.equal(checkIdentity(main,'main',origin),24);
  assert.equal(checkIdentity({...main,CFBundleVersion:'25'},'main',origin),25);
  for(const candidate of [isolated,{...main,CFBundleIdentifier:mainID+'24'},{...main,CarryOrigin:loopback},
    {...main,CFBundleURLTypes:isolated.CFBundleURLTypes},{...main,CFBundleDisplayName:'Another Copy'},
    {...main,DTPlatformName:'iphoneos'}])assert.throws(()=>checkIdentity(candidate,'main',origin));
  assert.throws(()=>checkIdentity({...main,CarryOrigin:loopback},'main',loopback));
});

test('Carry Test accepts only the simulator loopback build and its separate callback',()=>{
  assert.equal(checkIdentity(isolated,'isolated'),24);
  for(const candidate of [main,{...isolated,CarryCallback:main.CarryCallback},
    {...isolated,CFBundleURLTypes:main.CFBundleURLTypes},{...isolated,CFBundleIdentifier:mainID},
    {...isolated,CFBundleIdentifier:testID+'24'},{...isolated,CarryOrigin:origin},
    {...isolated,DTPlatformName:'iphoneos'}])assert.throws(()=>checkIdentity(candidate,'isolated'));
});

test('an isolated run key must be a single generated directory name',()=>{
  assert.equal(runKey('recovery-X9v16K'),'recovery-X9v16K');
  for(const key of ['', 'manual','recovery-../abc','recovery-X9v16K\n','recovery-X9v16K/..',
    'recovery-X9v16/','recovery-12345','river-123456789abc'])assert.throws(()=>runKey(key));
});
