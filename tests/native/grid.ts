// Measure only the two invented marks from the grid UI test. Use the original
// unscaled screenshots so a zoom label or an unchanged stroke count cannot pass.
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { basename, join } from 'node:path';
import { chromium } from '@playwright/test';

const dir=process.argv[2];
assert(dir,'Supply the attachment export directory for one Apple test run.');
type Attachment={suggestedHumanReadableName:string;exportedFileName:string};
const manifest:{attachments:Attachment[]}[]=JSON.parse(readFileSync(join(dir,'manifest.json'),'utf8'));
const files=manifest.flatMap(test=>test.attachments);
const browser=await chromium.launch();
try {
  const page=await browser.newPage({offline:true});
  async function measure(stage:string) {
    const matches=files.filter(a=>a.suggestedHumanReadableName.startsWith('Grid '+stage+'_'));
    assert.equal(matches.length,1,'Expected one grid image for '+stage);
    const path=matches[0].exportedFileName;
    assert.equal(basename(path),path);
    assert(path.endsWith('.png'));
    const data=readFileSync(join(dir,path)).toString('base64');
    const result=await page.evaluate(async data=>{
      const img=new Image();
      img.src='data:image/png;base64,'+data;
      await img.decode();
      const canvas=document.createElement('canvas');
      const w=canvas.width=img.naturalWidth,h=canvas.height=img.naturalHeight;
      const ctx=canvas.getContext('2d')!;
      ctx.drawImage(img,0,0);
      const pixels=ctx.getImageData(0,0,w,h).data;
      const columns=new Float64Array(w),rows=new Float64Array(h);
      const ink:[number,number][]=[];
      for(let y=0;y<h;y++) for(let x=0;x<w;x++) {
        const i=(y*w+x)*4,r=pixels[i],g=pixels[i+1],b=pixels[i+2];
        // Exclude the rounded viewport corners and scroll bars.
        if(Math.max(r,g,b)<146 && x>w*.15 && x<w*.85 && y>h*.1 && y<h*.9) ink.push([x,y]);
        // A compact grid line can be spread across two rows. Its blue channel can
        // match the paper's red channel even though the green excess is visible.
        const grid=2*(g-r)+(b-r);
        if(r>160 && grid>0) {columns[x]+=grid; rows[y]+=grid;}
      }
      function lines(profile:Float64Array) {
        const peaks:number[]=[],threshold=Math.max(...profile)*.32;
        for(let i=1;i+1<profile.length;i++)
          if(profile[i]>threshold && profile[i]>profile[i-1] && profile[i]>=profile[i+1]) peaks.push(i);
        return peaks;
      }
      const xs=lines(columns),ys=lines(rows);
      if(ink.length<60 || xs.length<5 || ys.length<5) throw new Error('Missing grid or ink.');
      const split=ink.reduce((v,[x])=>v+x,0)/ink.length;
      return [true,false].map(left=>{
        const mark=ink.filter(([x])=>(x<split)===left);
        const x=mark.reduce((v,[a])=>v+a,0)/mark.length;
        const y=mark.reduce((v,[,b])=>v+b,0)/mark.length;
        return {x,y,dx:Math.min(...xs.map(i=>Math.abs(i-x))),dy:Math.min(...ys.map(i=>Math.abs(i-y)))};
      });
    },data);
    for(const point of result) assert(point.dx<=2.5 && point.dy<=2.5,'Pen drift at '+stage+' ('+point.dx.toFixed(2)+', '+point.dy.toFixed(2)+' px)');
    // The pen centers were placed six columns and seven rows apart.
    const columns=Math.abs(result[0].x-result[1].x),rows=Math.abs(result[0].y-result[1].y);
    const pitch=Math.min(columns,rows)/6;
    assert(pitch>5 && Math.abs(Math.max(columns,rows)/7-pitch)<1,'Distorted ink at '+stage);
    return {points:result,pitch};
  }
  const start=await measure('fitted'),zoom=await measure('zoomed'),pan=await measure('panned');
  await measure('landscape');
  const end=await measure('restored');
  assert(zoom.pitch>start.pitch*1.4,'Pinch did not enlarge the drawing.');
  assert(Math.abs(pan.pitch-zoom.pitch)<1,'Pan changed the scale.');
  for(const i of [0,1]) {
    const delta=(axis:'x'|'y')=>Math.abs(pan.points[i][axis]-zoom.points[i][axis]);
    assert(delta('x')>5 && delta('y')>5,'Pan did not move the drawing on both axes.');
    assert(Math.abs(start.points[i].x-end.points[i].x)<=2 && Math.abs(start.points[i].y-end.points[i].y)<=2,
      'Fitting the page did not restore the original marks.');
  }
  if(process.argv[3]==='--position') {
    const saved=await measure('bookmark');
    assert(saved.pitch>start.pitch*1.4,'Expected a magnified sheet.');
    for(const stage of ['returned','reopened']) {
      const current=await measure(stage);
      assert(Math.abs(current.pitch-saved.pitch)<1,'Lost zoom on '+stage);
      for(const i of [0,1]) {
        const before=saved.points[i],after=current.points[i];
        assert(Math.abs(before.x-after.x)<=2 && Math.abs(before.y-after.y)<=2,
          'Lost paper position on '+stage+' ('+(before.x-after.x).toFixed(2)+', '+(before.y-after.y).toFixed(2)+' px)');
      }
    }
    console.log('Both marks returned within two pixels after switching sheets and restarting.');
  }
  if(process.argv[3]==='--viewport') {
    await measure('compact');
    console.log('Both generated marks stayed aligned through zoom, pan, wide and compact resizing and fit.');
  } else console.log('Both marks stayed on the grid through pinch, pan, rotation and fit.');
} finally { await browser.close(); }
