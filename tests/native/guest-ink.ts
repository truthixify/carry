// First launch on the dedicated iPad simulator. Keep the account endpoint
// unavailable and count connections without reading any request content.
import { strict as assert } from 'node:assert';
import { once } from 'node:events';
import { readFileSync, realpathSync } from 'node:fs';
import { createServer } from 'node:net';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from '@playwright/test';
import { Devices } from './devices.ts';
import { coordinate } from './simulator.ts';

const devices=new Devices();
await devices.checkApple(['iPad']);
let connections=0;
const endpoint=createServer(socket=>{ connections++; socket.destroy(); });
endpoint.listen(42773,'127.0.0.1');
await once(endpoint,'listening');

type Saved={note:string; id:string; stamp:string; drawing:string; preview:string};
async function collect() {
  const {signal,storeRoot,finish}=await coordinate(devices,'iPad','testFirstGuestDrawingWithoutService',true);
  async function saved(step:string,previousStamp?:string):Promise<Saved> {
    const resume=await signal(step);
    try {
      const root=storeRoot();
      assert(root);
      const path=join(root,'local.json');
      assert.equal(realpathSync(path),path);
      for(let i=0;i<60;i++) {
        const book=JSON.parse(readFileSync(path,'utf8'));
        assert(!book.account && book.drafts.length===1);
        const {write,pending}=book.drafts[0];
        assert(!pending && write.owner==='guest' && !write.title && !write.text);
        assert.equal(write.note,book.selected);
        assert.equal(write.pages.length,1);
        const sheet=write.pages[0];
        assert(sheet.id && sheet.drawing && sheet.stamp && !sheet.removed && sheet.format==='pencilkit-1');
        if(sheet.preview && sheet.stamp!==previousStamp) {
          return {note:write.note,id:sheet.id,stamp:sheet.stamp,drawing:sheet.drawing,preview:sheet.preview};
        }
        await delay(150);
      }
      throw new Error('Missing saved change or matching preview at '+step);
    } finally { resume(); }
  }
  const original=await saved('drawn');
  const opened=await saved('opened');
  const moved=await saved('moved',original.stamp);
  const undone=await saved('undone',moved.stamp);
  const redone=await saved('redone',undone.stamp);
  const reopened=await saved('reopened');
  await finish();
  assert.deepEqual(opened,original,'First restart changed the original drawing or preview.');
  assert.deepEqual(reopened,redone,'Second restart changed the edited drawing or preview.');
  for(const edit of [moved,undone,redone]) {
    assert.equal(edit.note,original.note);
    assert.equal(edit.id,original.id);
  }
  assert(original.drawing!==moved.drawing && moved.drawing!==undone.drawing && undone.drawing!==redone.drawing);
  return [original,moved,undone,redone];
}

const states=await collect().finally(()=>endpoint.close());
assert.equal(connections,0,'Guest writing contacted the account service.');
const browser=await chromium.launch();
try {
  const viewer=await browser.newPage({offline:true});
  const results=await viewer.evaluate(async previews=>{
    const canvas=document.createElement('canvas');
    canvas.width=1152;
    canvas.height=1536;
    const ctx=canvas.getContext('2d',{willReadFrequently:true})!;
    return Promise.all(previews.map(async preview=>{
      const image=new Image();
      image.src='data:image/png;base64,'+preview;
      await image.decode();
      if(image.naturalWidth!==canvas.width || image.naturalHeight!==canvas.height) throw Error('Wrong preview size.');
      ctx.drawImage(image,0,0);
      const data=ctx.getImageData(0,0,canvas.width,canvas.height).data;
      // Separate the two black strokes from the light ruled background.
      const points=[{x:0,y:0,n:0},{x:0,y:0,n:0}];
      for(let i=0;i<data.length;i+=4) {
        if(data[i]>=120 || data[i+1]>=120 || data[i+2]>=120) continue;
        const pixel=i/4;
        const y=Math.floor(pixel/canvas.width);
        const p=points[y<canvas.height*0.55?0:1];
        p.x+=pixel%canvas.width;
        p.y+=y;
        p.n++;
      }
      return points.map(({x,y,n})=>({x:x/n,y:y/n,n}));
    }));
  },states.map(state=>state.preview));
  const [original,moved,undone,redone]=results;
  for(const points of results) for(const p of points) assert(p.n>100,'Missing mark.');
  function same(a:typeof original[number],b:typeof original[number]) {
    assert(Math.abs(a.x-b.x)<2 && Math.abs(a.y-b.y)<2,'Unexpected change in mark position.');
  }
  for(const pair of results.slice(1)) same(original[1],pair[1]);
  assert(moved[0].y-original[0].y>50,'The lasso did not move the first stroke.');
  same(original[0],undone[0]);
  same(moved[0],redone[0]);
  console.log('Guest iPad, three launches, no service connections. One stroke moved',
    Math.round(moved[0].y-original[0].y),'px. Undo and redo kept the second stroke fixed.');
} finally {
  await browser.close();
}
