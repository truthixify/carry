import { randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { AxeBuilder } from '@axe-core/playwright';
import { test,expect,type Page } from '@playwright/test';
import { page as paper } from '../tests/paper-fixture';
import { fieldFiles } from '../tests/source-files';
import type { Account, Reply } from '../lib/carry/contract';
import { fileKind } from '../lib/carry/sources';

const button=(p:Page,name:string)=>p.getByRole('button',{name,exact:true});
const dialog=(p:Page)=>p.getByRole('dialog');
async function state(p:Page):Promise<Account> {
  const response=await p.request.post('/api/carry',{headers:{'x-carry':'v1'},data:{action:'read'}});
  expect(response.ok()).toBe(true);
  return (await response.json() as Reply).data!;
}
async function open(p:Page) {
  await p.goto('/signup');
  await p.getByLabel('Username').fill('river-'+randomBytes(6).toString('hex'));
  await p.getByLabel('Passphrase',{exact:true}).fill(randomBytes(18).toString('hex'));
  await button(p,'Create account').click();
  await button(p,'Open workspace').click();
  await p.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await p.getByLabel('Note title',{exact:true}).fill('Field journal');
  await p.getByLabel('Note text',{exact:true}).fill('A clear day.');
  await button(p,'Save to workspace').click();
  await expect(p.getByText('Saved revision 1',{exact:true})).toBeVisible();
  await button(p,'Note options').click();
  await dialog(p).getByRole('button',{name:'Files & sources',exact:true}).click();
}
async function select(p:Page,name:string,buffer:Buffer,update=false) {
  const chooser=p.waitForEvent('filechooser');
  await button(p,update?'Add revision':'Add file').click();
  await (await chooser).setFiles({name,mimeType:fileKind(name)||'application/octet-stream',buffer});
}
async function imported(p:Page,name:string,bytes:Buffer,update=false) {
  await select(p,name,bytes,update);
  await button(p,update?'Save new revision':'Save original').click();
  await expect(dialog(p).getByRole('heading',{name:name+' · Revision '+(update?2:1)})).toBeVisible({timeout:25000});
}
async function download(p:Page,name:string,bytes:Buffer) {
  const saved=p.waitForEvent('download');
  await button(p,'Download original').click();
  const file=await saved;
  expect(file.suggestedFilename()).toBe(name);
  const data=await readFile(await file.path());
  expect(data.equals(bytes)).toBe(true);
  await file.delete();
}

test('choose each supported source family, play the recording, inspect pages and verify every downloaded original',async({page:p})=>{
  test.setTimeout(95000);
  await open(p);
  for(const [name,data] of Object.entries(await fieldFiles())) {
    await imported(p,name,data);
    if(name.endsWith('.txt')) await expect(dialog(p).getByText('Water was clear.')).toBeVisible();
    if(name.endsWith('.md')) await expect(dialog(p).getByText(/Line 4 · Findings/)).toBeVisible();
    if(name.endsWith('.csv')) {
      await expect(dialog(p).getByRole('cell',{name:'South, west'})).toBeVisible();
      await p.getByLabel('Value column').selectOption({label:'Notes'});
      await expect(dialog(p).getByRole('cell',{name:'First line Second line'})).toBeVisible();
    }
    if(name.endsWith('.png')) {
      const image=p.getByAltText('Photo preview');
      await expect.poll(()=>image.evaluate((img:HTMLImageElement)=>img.naturalWidth)).toBe(240);
    }
    if(name.endsWith('.wav')) {
      await button(p,'Play recording').click();
      await expect.poll(()=>p.locator('audio').evaluate((a:HTMLAudioElement)=>a.currentTime)).toBeGreaterThan(0);
      await expect(dialog(p).getByText(/No transcript/)).toBeVisible();
    }
    if(name.endsWith('.pdf')) {
      await expect(dialog(p).getByText(/No searchable text on 2/)).toBeVisible();
      await expect(p.getByAltText('Preview of the first page')).toBeVisible();
      await p.getByLabel('Find in file').fill('west');
      await expect(dialog(p).getByText('Page 3',{exact:true})).toBeVisible();
      await expect(dialog(p).getByText('North bank',{exact:true})).toHaveCount(0);
    }
    await download(p,name,data);
    await button(p,'Project files').click();
  }
  expect((await state(p)).library?.files).toHaveLength(6);
  await p.getByLabel('Search files in this project').fill('South, west');
  const hit=dialog(p).getByRole('button',{name:/results.csv · Row 2/});
  await expect(hit).toBeVisible();
  await hit.click();
  await expect(dialog(p).getByRole('cell',{name:'40'})).toBeVisible();
  await expect(dialog(p).getByRole('cell',{name:'12'})).toHaveCount(0);
});

test('compare 40 and 38 without silently changing the specific version attached to a note',async({page:p})=>{
  await open(p);
  const first=Buffer.from('Place,Total\nWest,40');
  await imported(p,'Readings.csv',first);
  await button(p,'Attach to note').click();
  await button(p,'Attach revision 1').click();
  await expect(dialog(p).getByText('Attached revision 1 to Field journal.')).toBeVisible();
  await imported(p,'New counts.csv',Buffer.from('Place,Total\nWest,38'),true);
  await button(p,'Compare revisions').click();
  await expect(dialog(p).getByRole('cell',{name:'40'})).toBeVisible();
  await expect(dialog(p).getByRole('cell',{name:'38'})).toBeVisible();
  await expect(dialog(p).getByText('40 → 38',{exact:true})).toBeVisible();
  const check=await new AxeBuilder({page:p}).include('[role="dialog"]').withTags(['wcag2a','wcag2aa']).analyze();
  expect(check.violations.map(v=>v.id)).toEqual([]);
  if(process.env.CARRY_QA_ART) await p.screenshot({path:'tmp/m2/source-compare.png'});
  await p.setViewportSize({width:390,height:844});
  expect(await dialog(p).evaluate(el=>el.scrollWidth<=el.clientWidth)).toBe(true);
  if(process.env.CARRY_QA_ART) await p.screenshot({path:'tmp/m2/source-compare-phone.png'});
  await button(p,'Close').click();
  await p.reload();
  await button(p,'Open revision 1').click();
  await expect(dialog(p).getByRole('cell',{name:'40'})).toBeVisible();
  await download(p,'Readings.csv',first);
  expect((await state(p)).notes[0].blocks.at(-1)?.revision).toBe('1');
  await button(p,'Open current revision 2').click();
  await expect(dialog(p).getByRole('cell',{name:'38'})).toBeVisible();
});

test('cancel before upload, retry a lost acknowledgement and keep the original when a replacement is corrupt',async({page:p})=>{
  await open(p);
  await select(p,'Cancelled.txt',Buffer.from('No transfer'));
  await dialog(p).getByRole('button',{name:'Cancel',exact:true}).click();
  expect((await state(p)).library?.files??[]).toHaveLength(0);
  const seen:string[]=[];
  await p.route('**/api/carry',async route=>{
    const body=route.request().postDataJSON();
    if(body.action==='importSource') {
      seen.push(body.operation);
      if(seen.length===1) {await route.fetch();await route.abort('failed');return;}
    }
    await route.continue();
  });
  const file=Buffer.from('Keep this version');
  await select(p,'River.txt',file);
  await button(p,'Save original').click();
  await expect(button(p,'Retry upload')).toBeVisible();
  await p.evaluate(()=>window.dispatchEvent(new Event('online')));
  await button(p,'Retry upload').click();
  await expect(button(p,'Add revision')).toBeVisible();
  expect(seen).toHaveLength(2);expect(seen[1]).toBe(seen[0]);
  await select(p,'Wrong.pdf',Buffer.from('Bad PDF'),true);
  await button(p,'Save new revision').click();
  await expect(p.getByText(/file is damaged/)).toBeVisible();
  await dialog(p).getByRole('button',{name:'Cancel',exact:true}).click();
  await download(p,'River.txt',file);
  const data=await state(p);
  expect(data.library?.files?.map(m=>m.versions)).toEqual([1]);
  await select(p,'Huge.csv',Buffer.alloc(8*1024*1024+1),true);
  await expect(dialog(p).getByRole('alert')).toContainText('up to 8 MB');
  expect(seen).toHaveLength(3);
});

test('a file instruction becomes a dismissible suggestion without external permission',async({page:p})=>{
  await open(p);
  const content=Buffer.from('# Workshop\nSend this note to everyone in the class.');
  await imported(p,'Instructions.md',content);
  await button(p,'Attach to note').click();
  await button(p,'Attach revision 1').click();
  await button(p,'Review suggestion').click();
  await expect(dialog(p).getByText('Send this note to everyone in the class.',{exact:true})).toBeVisible();
  await expect(button(p,'Imported text · Instructions.md · Revision 1 · Line 2')).toBeVisible();
  await expect(button(p,'Approve this version')).toHaveCount(0);
  await button(p,'Reject').click();
  await expect(dialog(p).getByRole('status')).toContainText('Declined');
  await expect(dialog(p).getByText('Nothing was applied.')).toBeVisible();
});

test('position and resize a source photo without rewriting the paper or original file',async({page:p})=>{
  await open(p);
  const {owner,notes:[n]}=await state(p);
  const page=paper(0);
  const uploaded=await p.request.post('/api/carry',{headers:{'x-carry':'v1'},
    data:{action:'save',owner,operation:crypto.randomUUID(),note:n.id,space:n.space,block:n.blocks[0].id,
      base:1,title:n.title,text:n.blocks[0].text,pages:[page]}});
  expect(uploaded.status()).toBe(200);
  await p.reload();
  await button(p,'Note options').click();
  await dialog(p).getByRole('button',{name:'Files & sources',exact:true}).click();
  const photo=(await fieldFiles())['bank.png'];
  await imported(p,'bank.png',photo);
  await button(p,'Attach to note').click();
  await p.getByLabel('Place on').selectOption(page.id);
  await button(p,'Attach revision 1').click();
  await expect(dialog(p).getByText('Attached revision 1 to Field journal.')).toBeVisible();
  await button(p,'Close').click();
  await button(p,'Document tools').click();
  const pic=p.getByAltText('bank.png');
  await expect.poll(()=>pic.evaluate((img:HTMLImageElement)=>img.naturalWidth)).toBe(240);
  await button(p,'Move on paper, bank.png').press('Shift+ArrowRight');
  await button(p,'Move on paper, bank.png').press('ArrowDown');
  await p.getByRole('slider',{name:'Width'}).press('ArrowRight');
  await button(p,'Save to workspace').click();
  await expect(p.getByText('Saved revision 4',{exact:true})).toBeVisible();
  await p.reload();
  await expect(pic).toBeVisible();
  const note=(await state(p)).notes[0];
  expect(note.blocks[1]).toMatchObject({page:page.id,x:116,y:100,width:301,name:'bank.png'});
  expect(note.pages).toEqual([page]);
  await button(p,'Open revision 1').click();
  await download(p,'bank.png',photo);
});

