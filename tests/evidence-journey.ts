import { randomUUID } from 'node:crypto';
import { expect, type Page, type Browser } from '@playwright/test';
import type { Account, Reply } from '../lib/carry/contract.ts';

export const button=(p:Page,name:string)=>p.getByRole('button',{name,exact:true});
const select=(p:Page,name:string)=>p.getByRole('combobox',{name,exact:true});
const body=(p:Page)=>p.getByRole('textbox',{name:'Note text',exact:true});
export async function state(p:Page):Promise<Account> {
  const response=await p.request.post('/api/carry',{headers:{'x-carry':'v1'},data:{action:'read'}});
  expect(response.status()).toBe(200);
  return (await response.json() as Reply).data!;
}
const opening='The first reading was clear.';
export async function evidenceDraft(p:Page,credentials:{handle:string;password:string},title='Field report') {
  await p.goto('/signup');
  await p.getByLabel('Username').fill(credentials.handle);
  await p.getByLabel('Passphrase',{exact:true}).fill(credentials.password);
  await button(p,'Create account').click();
  await button(p,'Open workspace').click();
  await p.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await p.getByLabel('Note title',{exact:true}).fill(title);
  await body(p).fill(opening);
  await button(p,'Save to workspace').click();
  await expect(p.getByText('Saved revision 1',{exact:true})).toBeVisible();
  await button(p,'Note options').click();
  await p.getByRole('dialog').getByRole('button',{name:'Files & sources'}).click();
  await p.locator('.box-sources>summary').click();
  await button(p,'Choose Box source').click();
  await select(p,'Box account').selectOption('field');
  await p.getByLabel('Intended use').fill('Check the response count');
  await button(p,'Import sample file').click();
  await expect(p.getByRole('dialog')).toContainText('Imported revision 101.');
  const source=(await state(p)).library!.files![0];
  await button(p,'Close').click();
  await button(p,'Document tools').click();
  await button(p,'Add paragraph').click();
  const paragraph=p.getByRole('textbox',{name:'Paragraph 2',exact:true});
  await paragraph.fill('Counted 40 responses at noon.');
  await paragraph.press('ControlOrMeta+a');
  await paragraph.press('ArrowLeft');
  for(let i=0;i<8;i++) await paragraph.press('ArrowRight');
  for(let i=0;i<2;i++) await paragraph.press('Shift+ArrowRight');
  await button(p,'Attach question or comment').click();
  await select(p,'Attach as').selectOption('citation');
  await p.getByRole('textbox',{name:'Citation details',exact:true}).fill('River census');
  await select(p,'Evidence file').selectOption(source.file);
  await select(p,'Row key').selectOption('West');
  await expect(p.locator('.evidence-reading')).toContainText('40');
  await expect(p.locator('.evidence-reading')).toContainText('Revision 101',{ignoreCase:true});
  await button(p,'Attach to passage').click();
  await expect(p.getByText('River census',{exact:false}).first()).toBeVisible();
  const save=async()=>{
    await button(p,'Save to workspace').click();
    await expect(p.getByText('Saved revision 2',{exact:true})).toBeVisible();
  };
  const second=async(browser:Browser)=>{
    const other=await (await browser.newContext()).newPage();
    await other.goto(p.url());
    await other.getByLabel('Username').fill(credentials.handle);
    await other.getByLabel('Passphrase',{exact:true}).fill(credentials.password);
    await button(other,'Sign in').click();
    await expect(body(other)).toHaveValue(opening);
    return other;
  };
  return {second,save,source};
}
export async function changeSample(p:Page,scenario='revised') {
  const data=await state(p);
  const {id:connection,space}=data.library!.box![0];
  for(const command of [{kind:'simulate',scenario,connection},{kind:'refresh',connection}]) {
    const result=await p.request.post('/api/carry',{headers:{'x-carry':'v1'},
      data:{action:'box',operation:randomUUID(),owner:data.owner,space,command}});
    expect(result.status()).toBe(200);
  }
}
