// A foreground phone keeps its private paragraph while the owner advances the
// accepted place in a different window. Only the isolated relay loses connectivity.
import { strict as assert } from 'node:assert';
import { resolve } from 'node:path';
import { chromium,expect } from '@playwright/test';
import { state } from '../evidence-journey.ts';
import { dialogue,click } from '../sharing-journey.ts';
import { fieldwork,savePlace,sourceTask,send } from '../navigation-journey.ts';
import { Devices } from './devices.ts';
import { coordinate } from './simulator.ts';
import { RecoveryRelay,origin } from './relay.ts';

const devices=new Devices();
await devices.check();
assert((await devices.checkApple(['iPhone','iPad']))>=17);
const relay=new RecoveryRelay(devices.directory);
const browser=await chromium.launch();
const build=process.argv[2]?resolve(process.argv[2]):undefined;
try {
  await relay.start(build);
  const web=await browser.newPage({baseURL:origin});
  const {n,space,twin,owner,second,third,ask,mutation}=await fieldwork(web,devices.user);
  await sourceTask(web,n.id);
  await click(web,'Save my place with this passage');
  await savePlace(web,second.id,ask.id);
  await click(web,'Close');
  const snap=await state(web);
  assert.equal(snap.notes[0].id,n.id);
  assert.equal(snap.library?.checkpoints?.[0].position?.block,second.id);
  const phone=await coordinate(devices,'iPhone','testKeepSectionOpen');
  const allow=await phone.signal('changing');
  let received=false;
  relay.beforeReadReply=async(label,r)=>{
    if(label==='iPhone' && r.data?.library?.checkpoints?.[0]?.position?.block===third.id) received=true;
  };
  try {
    await click(web,'Note options');
    await dialogue(web,'Save my place').click();
    await savePlace(web,third.id,ask.id,true);
    await expect.poll(()=>received,{timeout:21000,intervals:[200,500]}).toBe(true);
  } finally {allow();}
  await phone.finish();
  await click(web,'Close');
  const accepted=await state(web);
  assert.equal(accepted.library?.checkpoints?.[0].position?.source?.revision,'101');
  assert(!JSON.stringify(accepted).includes('Private note'));
  assert.equal(accepted.notes[0].blocks[1].text,second.text);
  assert.equal(relay.saves.length,0);
  await relay.restart(build);
  await devices.apple('iPhone','testReopenPrivateSection');
  await devices.apple('iPad','testFollowNewPlace');
  relay.faults.set('iPad','offline');
  await devices.apple('iPad','testCaptureWhileOffline');
  assert.equal((await state(web)).library?.captures?.length??0,0);
  relay.faults.delete('iPad');
  await relay.restart(build);
  await devices.apple('iPad','testReopenCapture');
  const clips=(await state(web)).library?.captures;
  assert.equal(clips?.length,1);
  const clip=clips![0];
  assert.equal(clip.title,'Blue river delta');
  assert(!clip.note&&!clip.space);
  const search=async(id:string)=>(await send(web,{action:'searchWorkspace',owner,spaces:[id],scope:'both',kind:'all',query:clip.title})).results!.hits;
  assert.equal((await search(space)).length,0);
  assert.equal((await search(twin)).length,0);
  await send(web,{action:'renameSpace',...mutation(),space:twin,previous:snap.spaces.find(s=>s.id===twin)!.title,title:'Habitat study'});
  await devices.apple('iPhone','testFileTabletClip');
  const saved=await state(web);
  const filed=saved.library?.captures?.find(c=>c.id===clip.id);
  assert(filed?.note&&filed.space===twin);
  const repeated=await send(web,{action:'clip',...mutation(),clip:clip.id,command:{kind:'file',space:twin}});
  assert.equal(repeated.receipt?.note,filed.note);
  assert.equal((await search(space)).length,0);
  assert.deepEqual([...new Set((await search(twin)).map(h=>h.note))],[filed.note]);
  await relay.restart(build);
  await devices.apple('iPhone','testFindTabletClip');
  assert.equal((await state(web)).notes.filter(n=>n.title===clip.title).length,1);
  assert.deepEqual(relay.errors,[]);
  console.log('Exact place, private draft, offline capture and single filing passed across both Apple clients and the browser and three restarts.');
} finally {
  await browser.close();
  await relay.close();
}
