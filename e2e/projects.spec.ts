import { test, expect, type Page } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import { randomBytes } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { state } from '../tests/evidence-journey';
import { send } from '../tests/navigation-journey';
import { page as paper } from '../tests/paper-fixture';

const user=()=>({handle:'field-'+randomBytes(6).toString('hex'),password:randomBytes(18).toString('hex')});
const button=(p:Page,name:string)=>p.getByRole('button',{name,exact:true});
const main=(p:Page,name:string)=>p.getByRole('main').getByRole('button',{name,exact:true});
const yes=(p:Page,name:string)=>p.getByRole('dialog').getByRole('button',{name,exact:true});
async function enter(p:Page,u=user(),existing=false) {
  await p.goto(existing?'/login':'/signup');
  await p.getByLabel('Username').fill(u.handle);
  await p.getByLabel('Passphrase',{exact:true}).fill(u.password);
  await button(p,existing?'Sign in':'Create account').click();
  if(!existing) await button(p,'Open workspace').click();
  await expect(p.getByRole('button',{name:/Sync status/})).toBeVisible();
  return u;
}
async function write(p:Page,name:string,text:string) {
  await p.getByLabel('Note title',{exact:true}).fill(name);
  await p.getByLabel('Note text',{exact:true}).fill(text);
  await button(p,'Save to workspace').click();
  await expect(p.getByText('Saved revision 1',{exact:true})).toBeVisible();
  return p.url();
}
async function project(p:Page,name='Field biology',note='Pond census',text='Six herons on the west bank.') {
  await main(p,'New space').click();
  await p.getByLabel('Space name').fill(name);
  await yes(p,'Create and write').click();
  const url=await write(p,note,text);
  await p.locator('button.desk-crumb').click();
  await expect(main(p,'Manage project')).toBeVisible();
  return url;
}
async function settings(p:Page) {
  await main(p,'Manage project').click();
  await expect(p.getByRole('dialog')).toBeVisible();
}
async function accessible(p:Page) {
  const result=await new AxeBuilder({page:p}).withTags(['wcag2a','wcag2aa','wcag21aa']).analyze();
  expect(result.violations.map(v=>[v.id,v.nodes.map(n=>n.target)])).toEqual([]);
}
async function fits(p:Page) {
  expect(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth&&
    Array.from(document.querySelectorAll('.desk-scroll,.modal,.project-form')).every(el=>el.scrollWidth<=el.clientWidth+1))).toBe(true);
}

test('a folder, tags, project goal and due task survive a refresh and archive cycle',async({page:p})=>{
  await enter(p);
  await project(p);
  await settings(p);
  await p.getByLabel('Goal').fill('Compare birds on either side of the bridge.');
  await p.getByLabel('Priority').selectOption('high');
  await p.getByLabel('Due date').fill('2027-03-04');
  await p.getByLabel('Tags').fill('Fieldwork, spring');
  await yes(p,'Save project').click();
  await expect(p.getByText('Compare birds on either side of the bridge.')).toBeVisible();
  await main(p,'New folder').click();
  await p.getByLabel('Folder name').fill('First semester');
  await main(p,'Save folder').click();
  await p.locator('.project-group .note-row').first().click();
  await button(p,'Note options').click();
  await yes(p,'Organize note').click();
  await p.getByRole('combobox',{name:'Folder',exact:true}).selectOption({label:'First semester'});
  await p.getByLabel('Tags').fill('wetlands, dawn');
  await p.getByLabel('Pin this note').check();
  await yes(p,'Save organization').click();
  await p.locator('button.desk-crumb').click();
  await main(p,'Tasks').click();
  await main(p,'Add task').click();
  await p.getByLabel('Task',{exact:true}).fill('Review the census');
  await p.getByLabel('Due date').fill('2022-03-04');
  await p.getByLabel('Related note').selectOption({label:'Pond census'});
  await main(p,'Save task').click();
  await expect(main(p,'Complete Review the census')).toBeVisible();
  await main(p,'Activity').click();
  await expect(p.getByText('Added task',{exact:true})).toBeVisible();
  await p.reload();
  const find=p.getByRole('searchbox',{name:'Search this project'});
  await find.fill('dawn heron semester');
  await expect(p.locator('.project-group .note-row')).toHaveCount(1);
  await find.fill('lighthouse');
  await expect(p.locator('.project-group .note-row')).toHaveCount(0);
  await find.fill('');
  await accessible(p);
  await fits(p);
  if(process.env.CARRY_QA_ART) await p.screenshot({path:'tmp/m2/project-desktop.png'});
  await main(p,'All notes').click();
  await expect(main(p,'Complete Review the census')).toBeVisible();
  await main(p,'Field biology').click();
  await settings(p);
  await yes(p,'Archive').click();
  await expect(p.getByRole('dialog')).toContainText('1 task');
  await yes(p,'Archive project').click();
  await expect(main(p,'Manage project')).toHaveCount(0);
  await expect(main(p,'Complete Review the census')).toHaveCount(0);
  await expect(p.getByText('Pond census')).toHaveCount(0);
  await button(p,'Archive & Trash').click();
  await yes(p,'Restore').click();
  await expect(p.getByText(/Restored. Jobs/)).toBeVisible();
  await yes(p,'Close').click();
  await expect(main(p,'Complete Review the census')).toBeVisible();
  await main(p,'Field biology').click();
  await expect(p.getByRole('heading',{name:'First semester'})).toBeVisible();
  await expect(p.getByText(/#wetlands/)).toBeVisible();
  await main(p,'Activity').click();
  await expect(p.getByText('Added task',{exact:true})).toBeVisible();
});

test('copies, moves and exports work on a narrow screen and private notes stay out of copies',async({page:p})=>{
  await p.setViewportSize({width:375,height:760});
  await enter(p);
  const first=await project(p);
  await main(p,'New note').click();
  await write(p,'Field notes','A private location.');
  await button(p,'Note options').click();
  await yes(p,'Organize note').click();
  await p.getByLabel(/Private ·/).check();
  await yes(p,'Save organization').click();
  await p.locator('button.desk-crumb').click();
  await fits(p);
  if(process.env.CARRY_QA_ART) await p.screenshot({path:'tmp/m2/project-phone.png'});
  await settings(p);
  await fits(p);
  await yes(p,'Duplicate project').click();
  await p.getByLabel('Copy name').fill('Spring term');
  await expect(p.getByRole('dialog')).toContainText('1 private or trashed');
  await yes(p,'Make a copy').click();
  await expect(p.getByRole('heading',{name:'Spring term'})).toBeVisible();
  await expect(p.getByRole('main').getByText('Field notes',{exact:true})).toHaveCount(0);
  await expect(p.locator('.project-group .note-row')).toHaveCount(1);
  await expect(p.getByRole('main')).not.toContainText('A private location.');
  await settings(p);
  await yes(p,'Export project').click();
  const pending=p.waitForEvent('download');
  await yes(p,'Download project data').click();
  const downloaded=await pending;
  const exported=JSON.parse(await readFile(await downloaded.path(),'utf8'));
  expect(exported.notes).toHaveLength(1);
  expect(exported.notes[0].id).not.toBe(first.split('/').at(-1));
  expect(JSON.stringify(exported)).not.toContain('private location');
  await p.goto(first);
  await button(p,'Note options').click();
  await yes(p,'Organize note').click();
  await p.getByLabel('Destination project').selectOption({label:'Spring term'});
  await yes(p,'Move note').click();
  await expect(p.getByRole('dialog')).toContainText('Spring term');
  await yes(p,'Move note').click();
  await expect(p.locator('.desk-crumb')).toHaveText('Spring term');
  expect(p.url()).toBe(first);
  await p.reload();
  await expect(p.getByLabel('Note text')).toHaveValue('Six herons on the west bank.');
  await expect(p.getByText('Saved revision 2',{exact:true})).toBeVisible();
});

test('a stale offline draft stays recoverable after interrupted permanent removal on another device',async({page:p,browser})=>{
  const u=await enter(p);
  const original=await project(p);
  const {owner,notes:[note]}=await state(p);
  const live=paper(1),removed={...paper(2),removed:true};
  const label=(page:string,text:string)=>({id:crypto.randomUUID(),kind:'sticker',page,text,x:120,y:80,width:380,height:80});
  await send(p,{action:'save',owner,note:note.id,space:note.space,operation:crypto.randomUUID(),
    block:note.blocks[0].id,text:String(note.blocks[0].text),base:1,title:note.title,pages:[live,removed],
    blocks:[...note.blocks,label(live.id,'Pond depth'),label(removed.id,'Removed sample')]});
  await p.reload();
  const old=await browser.newPage();
  try {
    await enter(old,u,true);
    await old.goto(original);
    const body=old.getByLabel('Note text');
    await expect(body).toHaveValue('Six herons on the west bank.');
    await old.context().setOffline(true);
    await body.fill('Two more by the reeds.');
    await button(old,'Document tools').click();
    await button(old,'Add table').click();
    await old.getByLabel('Row 1, column 1').fill('Count');
    await old.getByLabel('Row 2, column 2').fill('17');
    await expect(old.getByLabel('Text on paper',{exact:true})).toHaveCount(1);
    await old.getByLabel('Text on paper',{exact:true}).fill('Pond depth 30 cm');
    await settings(p);
    await yes(p,'Trash project').click();
    await yes(p,'Move to Trash').click();
    await button(p,'Archive & Trash').click();
    await yes(p,'Delete permanently').click();
    await expect(yes(p,'Delete permanently')).toBeDisabled();
    await p.getByLabel('Type DELETE to confirm').fill('DELETE');
    await p.route('**/api/carry',async route=>{
      if(route.request().postDataJSON().change?.kind==='finishRemoval') await route.abort();
      else await route.continue();
    });
    await yes(p,'Delete permanently').click();
    await expect(yes(p,'Resume removal')).toBeVisible();
    await p.unroute('**/api/carry');
    await p.reload();
    await button(p,'Archive & Trash').click();
    await yes(p,'Resume removal').click();
    await expect(p.getByText('Permanent removal complete.')).toBeVisible();
    await old.context().setOffline(false);
    await old.reload();
    await expect(body).toHaveValue('Two more by the reeds.');
    await button(old,'Recover as a copy').click();
    await button(old,'Save to workspace').click();
    await expect(old.getByText('Saved revision 1',{exact:true})).toBeVisible();
    expect(old.url()).not.toBe(original);
    const [recovered]=(await state(old)).notes;
    expect(recovered.blocks.filter(b=>b.kind==='text').map(b=>b.text)).toContain('Pond depth 30 cm');
    expect(JSON.stringify(recovered)).not.toContain('Removed sample');
    expect(recovered.pages??[]).toEqual([]);
    await expect(old.locator('.desk-crumb')).toHaveText('Recovered notes');
    await p.goto(original);
    await expect(p.getByRole('heading',{name:'Note unavailable'})).toBeVisible();
    await expect(p.getByRole('main').getByText('Pond census')).toHaveCount(0);
    await expect(button(p,'Field biology')).toHaveCount(0);
    await expect(button(p,'Pond census')).toHaveCount(1);
    await button(p,'Pond census').click();
    await expect(p).toHaveURL(old.url());
    await expect(p.getByLabel('Note text')).toHaveValue('Two more by the reeds.');
    await button(p,'Document tools').click();
    await expect(p.getByLabel('Row 1, column 1')).toHaveValue('Count');
    await expect(p.getByLabel('Row 2, column 2')).toHaveValue('17');
    await expect(p.locator('.desk-crumb')).toHaveText('Recovered notes');
  } finally {await old.close();}
});
