import { expect, test, type Page } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import { readFile } from 'node:fs/promises';
import { randomBytes } from 'node:crypto';
import { page as paper } from '../tests/paper-fixture';
import type { Account, Reply, Request } from '../lib/carry/contract';

const button=(page:Page,name:string)=>page.getByRole('button',{name,exact:true});
const body=(page:Page)=>page.getByRole('textbox',{name:'Note text',exact:true});
const paragraph=(page:Page,index:number)=>page.getByRole('textbox',{name:'Paragraph '+index,exact:true});
async function create(page:Page) {
  await page.goto('/signup');
  const user={handle:'notes-'+randomBytes(6).toString('hex'),password:randomBytes(18).toString('hex')};
  await page.getByLabel('Username').fill(user.handle);
  await page.getByLabel('Passphrase',{exact:true}).fill(user.password);
  await button(page,'Create account').click();
  await button(page,'Open workspace').click();
  await page.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await page.getByLabel('Note title',{exact:true}).fill('Water quality');
  await body(page).fill('A study of two ponds.');
  return user;
}
async function save(page:Page,revision:number) {
  await button(page,'Save to workspace').click();
  await expect(page.getByText('Saved revision '+revision,{exact:true})).toBeVisible();
}
async function command(page:Page,input:Request):Promise<Reply> {
  const r=await page.request.post('/api/carry',{headers:{'x-carry':'v1'},data:input});
  expect(r.ok()).toBeTruthy();
  return r.json();
}
async function read(page:Page):Promise<Account> {return (await command(page,{action:'read'})).data!;}
async function select(page:Page,index:number,from:number,to=from) {
  const editor=index===1?body(page):paragraph(page,index);
  await editor.focus();
  await editor.press('ControlOrMeta+a');
  await editor.press('ArrowLeft');
  for(let i=0;i<from;i++) await editor.press('ArrowRight');
  for(let i=from;i<to;i++) await editor.press('Shift+ArrowRight');
  await expect.poll(()=>editor.evaluate((el:HTMLTextAreaElement)=>[el.selectionStart,el.selectionEnd])).toEqual([from,to]);
}

test('a selected question follows its paragraph and reattaches explicitly after a split',async({page})=>{
  await create(page);
  await button(page,'Document tools').click();
  await button(page,'Heading').click();
  await button(page,'Add paragraph').click();
  await paragraph(page,2).fill('Counted 40 responses at noon.');
  await select(page,2,8,20);
  await button(page,'Attach question or comment').click();
  await page.getByRole('textbox',{name:'Question',exact:true}).fill('Were all samples voluntary?');
  await page.getByLabel('Attribution').fill('Field tutor');
  await button(page,'Attach to passage').click();
  await expect(page.locator('.passage')).toContainText('40 responses');
  await save(page,1);
  const first=(await read(page)).notes[0];
  await button(page,'Move paragraph 2 up').click();
  await expect(body(page)).toHaveValue('Counted 40 responses at noon.');
  await save(page,2);
  await page.reload();
  await expect(page.locator('.passage')).toContainText('Field tutor');
  await button(page,'Revision 1').click();
  await expect(page.getByRole('dialog')).toContainText('Counted 40 responses at noon.');
  await button(page,'Close').click();
  await button(page,'Document tools').click();
  await select(page,1,11);
  await button(page,'Split paragraph').click();
  await expect(paragraph(page,2)).toHaveValue('responses at noon.');
  await expect(page.locator('.passage.detached')).toContainText('40 responses');
  await save(page,3);
  await select(page,2,0,9);
  await button(page,'Reattach selection').click();
  await button(page,'Reattach').click();
  await expect(page.locator('.passage.detached')).toHaveCount(0);
  await save(page,4);
  const current=(await read(page)).notes[0];
  const question=current.blocks.find(b=>b.kind==='annotation')!;
  expect(question.id).toBe(first.blocks[2].id);
  expect(question.excerpt).toBe('responses');
  expect(question.block).toBe(current.blocks[1].id);
  expect(question.revision).toBe(3);
  await button(page,'Merge paragraph 2 with previous').click();
  await expect(page.locator('.passage.detached')).toBeVisible();
  await button(page,'Undo local edit').click();
  await expect(page.locator('.passage.detached')).toHaveCount(0);
});

test('lists, table cells, rich paste, links, local undo and complete revision restore',async({page})=>{
  await create(page);
  await button(page,'Document tools').click();
  await select(page,1,0,7);
  await button(page,'Bold').click();
  await expect(page.locator('.mark-bold')).toHaveText('A study');
  await button(page,'Add bulleted list').click();
  await page.getByLabel('List item 1',{exact:true}).fill('Collect samples');
  await button(page,'List item').click();
  await page.getByLabel('List item 2',{exact:true}).fill('Record the day');
  await button(page,'Add table').click();
  for(const [i,text] of ['Day','Responses','Monday','40'].entries())
    await page.getByLabel('Row '+(Math.floor(i/2)+1)+', column '+(i%2+1)).fill(text);
  await button(page,'Insert link').click();
  await page.getByLabel('Link text').fill('Source page');
  await page.getByLabel('Web address').fill('https://example.org/river');
  await button(page,'Add link').click();
  await save(page,1);
  const first=(await read(page)).notes[0];
  expect(first.blocks.map(b=>b.kind)).toEqual(['text','list','table','link']);
  await page.getByLabel('Row 2, column 2').fill('38');
  await page.reload();
  await button(page,'Document tools').click();
  await expect(page.getByLabel('Row 2, column 2')).toHaveValue('38');
  await button(page,'Undo local edit').click();
  await expect(page.getByLabel('Row 2, column 2')).toHaveValue('40');
  await button(page,'Redo local edit').click();
  await expect(page.getByLabel('Row 2, column 2')).toHaveValue('38');
  await button(page,'Add paragraph').click();
  await paragraph(page,2).focus();
  await paragraph(page,2).evaluate(el=>{
    const html='<h2>Measurements</h2><p>Read <em>both</em> columns.</p><script>window.__unsafe=1</script>';
    const event=new Event('paste',{bubbles:true,cancelable:true});
    Object.defineProperty(event,'clipboardData',{value:{getData:(type:string)=>type==='text/html'?html:''}});
    el.dispatchEvent(event);
  });
  await expect(page.locator('.mark-italic')).toHaveText('both');
  await save(page,2);
  await page.reload();
  await expect(page.getByRole('cell',{name:'38'})).toBeVisible();
  await expect(page.getByRole('link',{name:'Source page'})).toHaveAttribute('href','https://example.org/river');
  await expect(page.getByText('Collect samples',{exact:true})).toBeVisible();
  await expect(page.getByText('window.__unsafe',{exact:false})).toHaveCount(0);
  await expect(page.locator('.mark-italic')).toHaveText('both');
  const checks=await new AxeBuilder({page}).withTags(['wcag2a','wcag2aa','wcag21aa']).analyze();
  expect(checks.violations.map(v=>[v.id,v.nodes.map(n=>n.target)])).toEqual([]);
  if(process.env.CARRY_QA_ART) await page.screenshot({path:'tmp/m2/document.png'});
  await button(page,'Revision history').click();
  await page.getByText(/Revision 1 · Web/).last().click();
  await button(page,'Restore full revision 1 as a new revision').click();
  await expect(page.getByText('Saved revision 3',{exact:true})).toBeVisible();
  const restored=(await read(page)).notes[0];
  expect(restored.blocks).toEqual(first.blocks);
  expect(restored.fromRevision).toBe(1);
  await expect(page.getByRole('cell',{name:'40'})).toBeVisible();
  await page.setViewportSize({width:360,height:720});
  await button(page,'Document tools').click();
  expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth&&
    document.querySelector('.desk-scroll')!.scrollWidth<=innerWidth)).toBe(true);
  if(process.env.CARRY_QA_ART) await page.screenshot({path:'tmp/m2/document-phone.png'});
});

test('a structured draft that changes after send preserves the unsent change and an accepted parallel edit',async({page})=>{
  await create(page);
  await button(page,'Document tools').click();
  await button(page,'Add paragraph').click();
  await paragraph(page,2).fill('Second');
  await save(page,1);
  const state=await read(page),n=state.notes[0];
  await paragraph(page,2).fill('Queued');
  let unblock!:()=>void;
  const waiting=new Promise<void>(resolve=>{unblock=resolve;});
  let sent!:()=>void;
  const sending=new Promise<void>(resolve=>{sent=resolve;});
  await page.route('**/api/carry',async route=>{
    if(route.request().postDataJSON().action==='save') {sent();await waiting;}
    await route.continue();
  });
  await button(page,'Save to workspace').click();
  try {
    await sending;
    await paragraph(page,2).fill('Edited during delivery');
    await command(page,{action:'save',owner:state.owner,operation:crypto.randomUUID(),note:n.id,space:n.space,
      block:n.blocks[0].id,base:1,text:'Independent change',title:n.title});
  } finally {unblock();}
  await expect(page.getByText('Revision 3 · Web',{exact:true})).toBeVisible();
  await expect(body(page)).toHaveValue('Independent change');
  await expect(paragraph(page,2)).toHaveValue('Edited during delivery');
  await save(page,4);
  const result=await read(page);
  expect(result.reviews).toEqual([]);
  expect(result.notes[0].blocks.map(b=>b.text)).toEqual(['Independent change','Edited during delivery']);
});

test('paper text moves in sheet coordinates while drawing bytes survive zoom, undo and restoration',async({page})=>{
  await create(page);
  await save(page,1);
  const {owner,notes:[n]}=await read(page);
  const sheet=paper(0);
  await command(page,{action:'save',owner,operation:crypto.randomUUID(),note:n.id,space:n.space,
    block:n.blocks[0].id,base:1,title:n.title,text:String(n.blocks[0].text),pages:[sheet]});
  await page.reload();
  await button(page,'Document tools').click();
  await button(page,'Add text to paper').click();
  await page.getByLabel('Text on paper',{exact:true}).fill('Delta height');
  const overlay=button(page,'Move on paper, Delta height');
  await overlay.press('Shift+ArrowRight');
  await overlay.press('ArrowDown');
  const coords=async()=>overlay.evaluate(el=>{
    const item=el.getBoundingClientRect(),paper=el.parentElement!.getBoundingClientRect();
    return [Math.round((item.x-paper.x)*768/paper.width),Math.round((item.y-paper.y)*1024/paper.height)];
  });
  expect(await coords()).toEqual([100,94]);
  await button(page,'Enlarge handwritten page').click();
  expect(await coords()).toEqual([100,94]);
  await save(page,3);
  const at3=(await read(page)).notes[0];
  expect(at3.pages).toEqual([sheet]);
  expect(at3.blocks[1]).toMatchObject({kind:'sticker',page:sheet.id,x:100,y:94,text:'Delta height'});
  await overlay.press('ArrowDown');
  await save(page,4);
  await button(page,'Revision history').click();
  await page.getByText(/Revision 3 · Web/).last().click();
  await button(page,'Restore full revision 3 as a new revision').click();
  await expect(page.getByText('Saved revision 5',{exact:true})).toBeVisible();
  const at5=(await read(page)).notes[0];
  expect(at5.blocks).toEqual(at3.blocks);
  expect(at5.pages).toEqual(at3.pages);
});

test('two offline versions of a paragraph can be deferred, compared and combined after reload',async({page,browser})=>{
  const user=await create(page);
  await button(page,'Document tools').click();
  await button(page,'Add paragraph').click();
  await paragraph(page,2).fill('Calm water.');
  await save(page,1);
  const other=await browser.newPage();
  try {
    await other.goto(page.url());
    await other.getByLabel('Username').fill(user.handle);
    await other.getByLabel('Passphrase',{exact:true}).fill(user.password);
    await button(other,'Sign in').click();
    await expect(paragraph(other,2)).toHaveValue('Calm water.');
    await other.context().setOffline(true);
    await paragraph(other,2).fill('Ducks upstream.');
    await body(page).fill('North and south ponds.');
    await paragraph(page,2).fill('Rain at noon.');
    await save(page,2);
    await other.context().setOffline(false);
    await button(other,'Save to workspace').click();
    await button(other,'Decide later').click();
    await other.reload();
    await button(other,'Compare two versions').click();
    const modal=other.getByRole('dialog');
    await expect(modal).toContainText('Rain at noon.');
    await expect(modal.getByLabel('Proposed paragraph 1')).toHaveValue('North and south ponds.');
    await expect(modal.getByLabel('Proposed paragraph 2')).toHaveValue('Ducks upstream.');
    await modal.getByLabel('Proposed paragraph 2').fill('Rain at noon. Ducks upstream.');
    await button(other,'Save combined version').click();
    await expect(other.getByText('Saved revision 3',{exact:true})).toBeVisible();
    await page.reload();
    await expect(body(page)).toHaveValue('North and south ponds.');
    await expect(paragraph(page,2)).toHaveValue('Rain at noon. Ducks upstream.');
    expect((await read(page)).reviews).toHaveLength(0);
  } finally {await other.close();}
});

test('a plain save turning into a mixed draft keeps independently inserted sections',async({page})=>{
  await create(page);
  await save(page,1);
  const data=await read(page),n=data.notes[0];
  await body(page).fill('Local report');
  let release!:()=>void;
  let began!:()=>void;
  const paused=new Promise<void>(resolve=>{release=resolve;});
  const started=new Promise<void>(resolve=>{began=resolve;});
  await page.route('**/api/carry',async route=>{
    if(route.request().postDataJSON().action==='save') {began();await paused;}
    await route.continue();
  });
  await button(page,'Save to workspace').click();
  try {
    await started;
    await button(page,'Document tools').click();
    await button(page,'Add table').click();
    await page.getByLabel('Row 1, column 1').fill('Draft table');
    await command(page,{action:'save',owner:data.owner,operation:crypto.randomUUID(),space:n.space,note:n.id,
      block:n.blocks[0].id,base:1,title:n.title,text:String(n.blocks[0].text),commands:['insert'],
      blocks:[...n.blocks,{kind:'text',id:crypto.randomUUID(),text:'Independent appendix'}]});
  } finally {release();}
  await expect(page.getByText('Revision 3 · Web',{exact:true})).toBeVisible();
  await expect(body(page)).toHaveValue('Local report');
  await expect(page.getByLabel('Row 1, column 1')).toHaveValue('Draft table');
  await save(page,4);
  const latest=await read(page);
  expect(latest.reviews).toEqual([]);
  expect(latest.notes[0].blocks.map(b=>b.text)).toContain('Independent appendix');
  expect(latest.notes[0].blocks).toHaveLength(3);
});

test('removed sheets stay out of text downloads and survive edits across hidden objects',async({page})=>{
  await create(page);
  await save(page,1);
  const {owner,notes:[n]}=await read(page);
  const sheet={...paper(0),removed:true};
  const label={kind:'sticker',id:crypto.randomUUID(),page:sheet.id,x:80,y:60,width:300,height:80,text:'Old field mark'};
  const right={kind:'text',id:crypto.randomUUID(),text:'Another sample.'};
  const update={action:'save' as const,owner,note:n.id,space:n.space,block:n.blocks[0].id,title:n.title};
  await command(page,{...update,base:1,text:String(n.blocks[0].text),operation:crypto.randomUUID(),
    pages:[sheet],blocks:[n.blocks[0],label,right]});
  await page.reload();
  await expect(paragraph(page,2)).toHaveValue(right.text);
  await expect(page.getByText(/Old field mark/)).toHaveCount(0);
  const [download]=await Promise.all([page.waitForEvent('download'),button(page,'Download text file').click()]);
  expect(await readFile(await download.path(),'utf8')).toBe(n.blocks[0].text+'\n\n'+right.text);
  await button(page,'Document tools').click();
  await expect(page.getByLabel('Text on paper',{exact:true})).toHaveCount(0);
  await button(page,'Move paragraph 2 up').click();
  await expect(body(page)).toHaveValue(right.text);
  await button(page,'Move paragraph 1 down').click();
  await button(page,'Merge paragraph 2 with previous').click();
  const merged=n.blocks[0].text+right.text;
  await expect(body(page)).toHaveValue(merged);
  await save(page,3);
  const [saved]=(await read(page)).notes;
  expect(saved.blocks).toEqual([{...n.blocks[0],text:merged},label]);
  await command(page,{...update,base:3,text:merged,operation:crypto.randomUUID(),
    pages:[{...sheet,stamp:crypto.randomUUID(),removed:false}]});
  await page.reload();
  await expect(page.getByText(/On paper · Old field mark/)).toBeVisible();
});
