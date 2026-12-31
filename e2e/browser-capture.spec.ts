import {test,expect,type Page} from '@playwright/test';
import {begin,click,dialogue,panel,enter} from '../tests/sharing-journey';
import {state} from '../tests/evidence-journey';

async function instruments(p:Page) {
  await p.addInitScript(()=>{
    // Local test signals exercise each engine's real AudioWorklet and canvas without permission to use the host's inputs.
    const test=window as unknown as {tracks:MediaStreamTrack[];voice:AudioContext;deny:string;requests:string[];picture:number};
    test.tracks=[];test.requests=[];
    Object.defineProperty(navigator.mediaDevices,'getUserMedia',{value:async (c:MediaStreamConstraints)=>{
      const kind=c.audio?'voice':'photo';
      test.requests.push(kind);
      if(test.deny===kind) throw new DOMException('Refused','NotAllowedError');
      let stream:MediaStream;
      if(c.audio) {
        const ctx=test.voice=new AudioContext();
        await ctx.resume();
        const buf=ctx.createBuffer(1,ctx.sampleRate,ctx.sampleRate);
        const samples=buf.getChannelData(0);
        for(let i=0;i<samples.length;i++) samples[i]=(Math.random()-.5)*.02;
        const node=ctx.createBufferSource();
        node.buffer=buf;node.loop=true;
        const destination=ctx.createMediaStreamDestination();
        node.connect(destination);node.start();stream=destination.stream;
      } else {
        const canvas=document.createElement('canvas');
        canvas.width=360;canvas.height=240;
        const ctx=canvas.getContext('2d')!;
        stream=canvas.captureStream(12);
        test.picture=window.setInterval(()=>{
          ctx.fillStyle='#f9ecdc';ctx.fillRect(0,0,360,240);
          ctx.fillStyle='#3c5045';ctx.fillText('Imaginary worksheet',12,50);
          if(!stream.active) clearInterval(test.picture);
        },60);
      }
      test.tracks.push(...stream.getTracks());
      return stream;
    }});
  });
}
const ended=(p:Page)=>p.evaluate(()=>(window as unknown as {tracks:MediaStreamTrack[]}).tracks.every(t=>t.readyState==='ended'));
const deny=(p:Page,kind:string)=>p.evaluate(k=>{(window as unknown as {deny:string}).deny=k;},kind);
const waitForSound=(p:Page)=>expect(panel(p).locator('.web-capture time')).toHaveText(/0:0[1-9] \/ 2:00/);
test('capture policy excludes anonymous and public pages, even with a session',async({page:p})=>{
  for(const path of ['/','/login','/app','/privacy','/help']) {
    const res=await p.request.get(path);
    expect(res.headers()['permissions-policy']).toBe('microphone=(), camera=(), geolocation=()');
  }
  await begin(p);
  for(const path of ['/app',new URL(p.url()).pathname]) {
    const r=await p.request.get(path);
    expect(r.headers()['permissions-policy']).toBe('microphone=(self), camera=(self), geolocation=()');
  }
  expect((await p.request.get('/')).headers()['permissions-policy']).toBe('microphone=(), camera=(), geolocation=()');
  expect((await p.request.get('/account/settings')).headers()['permissions-policy']).toBe('microphone=(), camera=(), geolocation=()');
});

test('synthetic microphone pauses, resumes and recovers after close without sending until explicitly requested',async({page:p})=>{
  await instruments(p);await begin(p);
  const actions:string[]=[];
  p.on('request',r=>{if(r.url().endsWith('/api/carry')&&r.method()==='POST') actions.push(r.postDataJSON().action);});
  await click(p,'Quick capture');await dialogue(p,'Voice').click();
  expect(await p.evaluate(()=>(window as unknown as {requests:string[]}).requests)).toEqual([]);
  await click(p,'Start recording');await waitForSound(p);
  await click(p,'Pause');await expect(panel(p)).toContainText('Paused');
  expect(await p.evaluate(()=>(window as unknown as {tracks:MediaStreamTrack[]}).tracks[0].enabled)).toBe(false);
  await click(p,'Resume');await click(p,'Stop recording');
  const audio=panel(p).getByLabel('Play local recording');
  await expect(audio).toBeVisible();
  await expect.poll(()=>ended(p)).toBe(true);
  await expect.poll(()=>audio.evaluate(el=>(el as HTMLAudioElement).duration)).toBeGreaterThan(.8);
  await audio.evaluate(el=>(el as HTMLAudioElement).play());
  await expect.poll(()=>audio.evaluate(el=>(el as HTMLAudioElement).currentTime)).toBeGreaterThan(0);
  await click(p,'Keep on this device');
  await p.reload();await click(p,'Quick capture');await click(p,'Voice');
  await panel(p).getByRole('button',{name:/Review recording/}).click();
  await expect(audio).toBeVisible();
  expect(actions).not.toContain('clip');
  await p.getByLabel('Capture title').fill('Chapter four');
  await click(p,'Send to Carry inbox');
  await expect(panel(p)).toContainText('Saved in your private inbox.');
  expect(actions.filter(a=>a==='clip')).toHaveLength(1);
  expect(actions.some(a=>/transcri|voice|deepgram/i.test(a))).toBe(false);
  const clips=(await state(p)).library?.captures??[];
  expect(clips).toHaveLength(1);
  expect(clips[0]).toMatchObject({title:'Chapter four',kind:'audio',origin:'microphone'});
  await expect(panel(p).getByRole('button',{name:/Review recording/})).toHaveCount(0);
});

test('camera and microphone refusals are independent, a retake is private and dismissal ends capture',async({page:p})=>{
  await instruments(p);await begin(p);await click(p,'Quick capture');
  for(const [mode,kind,button] of [['Camera','photo','Open camera'],['Voice','voice','Start recording']]) {
    await deny(p,kind);await click(p,mode);await click(p,button);
    await expect(panel(p)).toContainText('Access was denied.');
  }
  await click(p,'Camera');await click(p,'Open camera');await click(p,'Take photo');
  await expect(panel(p).getByAltText('Local photo')).toBeVisible();
  expect(await ended(p)).toBe(true);
  await click(p,'Discard and retake');await expect(dialogue(p,'Take photo')).toBeVisible();
  await dialogue(p,'Close').click();
  await expect.poll(()=>ended(p)).toBe(true);
  await click(p,'Quick capture');await click(p,'Camera');
  await expect(panel(p).getByRole('button',{name:/Review photo/})).toHaveCount(0);
  await click(p,'Open camera');await click(p,'Take photo');
  await click(p,'Send to Carry inbox');
  await expect(panel(p)).toContainText('Saved in your private inbox.');
  const captures=(await state(p)).library?.captures??[];
  expect(captures).toHaveLength(1);expect(captures[0].origin).toBe('camera');
  await click(p,'Text');await p.getByLabel('Capture text').fill('Typed alternative');
  await click(p,'Save unfiled');await expect(panel(p)).toContainText('Typed alternative');
});

test('an interrupted take survives reload and stays hidden from the next account',async({page:p})=>{
  await instruments(p);await begin(p);await click(p,'Quick capture');await click(p,'Voice');
  await click(p,'Start recording');await waitForSound(p);await p.reload();
  await click(p,'Quick capture');await click(p,'Voice');
  await panel(p).getByRole('button',{name:/Review recording/}).click();
  await expect(panel(p).getByLabel('Play local recording')).toBeVisible();
  expect((await state(p)).library?.captures??[]).toHaveLength(0);
  await p.context().clearCookies();
  await enter(p);await click(p,'Quick capture');await click(p,'Voice');
  await expect(dialogue(p,'Start recording')).toBeVisible();
  await expect(panel(p)).not.toContainText('Only in this browser');
  expect((await state(p)).library?.captures??[]).toHaveLength(0);
});
