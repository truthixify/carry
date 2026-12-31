import { type Page, expect } from '@playwright/test';
import { randomBytes } from 'node:crypto';

export const person=()=>({handle:'seminar-'+randomBytes(6).toString('hex'),password:randomBytes(20).toString('hex')});
export const click=(p:Page,name:string)=>p.getByRole('button',{name,exact:true}).click();
export const dialogue=(p:Page,name:string)=>p.getByRole('dialog').getByRole('button',{name,exact:true});
export const panel=(p:Page)=>p.getByRole('dialog');
export async function enter(p:Page,u=person()) {
  await p.goto('/signup');
  await p.getByLabel('Username').fill(u.handle);
  await p.getByLabel('Passphrase',{exact:true}).fill(u.password);
  await click(p,'Create account');
  await click(p,'Open workspace');
  await expect(p.getByRole('button',{name:/Sync status/})).toBeVisible();
  return u;
}
export async function begin(p:Page,u=person()) {
  await enter(p,u);
  await p.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await p.getByLabel('Note title',{exact:true}).fill('Riverside notes');
  await p.getByLabel('Note text',{exact:true}).fill('The first reading was clear.');
  await click(p,'Save to workspace');
  await expect(p.getByText('Saved revision 1',{exact:true})).toBeVisible();
  return u;
}
export async function feedback(p:Page) {
  await click(p,'Note options');
  await dialogue(p,'Feedback & sharing').click();
  await expect(p.getByLabel('Saved paragraph 1')).toHaveValue('The first reading was clear.');
}
export async function quote(p:Page,offset=4,n=13) {
  const input=p.getByLabel('Saved paragraph 1');
  await input.focus();
  await input.press('ControlOrMeta+a');
  await input.press('ArrowLeft');
  for(let i=0;i<offset;i++) await input.press('ArrowRight');
  for(let i=0;i<n;i++) await input.press('Shift+ArrowRight');
  await dialogue(p,'Use passage').click();
  await expect(panel(p).locator('blockquote').first()).toHaveText('first reading');
}
export async function openAddress(p:Page) {
  await p.getByRole('button',{name:/^Sharing/}).click();
  await expect(p.locator('.share-address code')).toBeVisible();
  return p.locator('.share-address code').innerText();
}
export async function preview(p:Page,address:string,role='editor') {
  await dialogue(p,'Share this note').click();
  await p.getByLabel('Recipient’s sharing address').fill(address);
  await p.getByRole('combobox',{name:'Role',exact:true}).selectOption(role);
  await dialogue(p,'Preview access').click();
  await expect(panel(p)).toContainText('Riverside notes');
  await expect(panel(p)).toContainText('Current versions only');
}
export async function invite(p:Page) {
  await dialogue(p,'Send invitation').click();
  await expect(panel(p)).toContainText('Invitation sent inside Carry.');
  await expect(dialogue(p,'Withdraw invitation')).toBeVisible();
}
export async function accept(p:Page) {
  await dialogue(p,'Refresh invitations').click();
  await dialogue(p,'Accept').click();
  await dialogue(p,'Confirm accept').click();
  await dialogue(p,'Open shared work').click();
  await expect(panel(p)).toContainText('Riverside notes');
}
