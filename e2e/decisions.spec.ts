import { test, expect, type Page, type Browser } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import { randomBytes } from 'node:crypto';
import type { Reply, Account } from '../lib/carry/contract';
const button=(p:Page,name:string)=>p.getByRole('button',{name,exact:true});
const dialog=(p:Page)=>p.getByRole('dialog');
const body=(p:Page)=>p.getByRole('textbox',{name:'Note text',exact:true});
async function open(p:Page) {
  await p.goto('/signup');
  const handle='river-'+randomBytes(6).toString('hex'),password=randomBytes(18).toString('hex');
  await p.getByLabel('Username').fill(handle);
  await p.getByLabel('Passphrase',{exact:true}).fill(password);
  await button(p,'Create account').click();
  await button(p,'Open workspace').click();
  await p.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await p.getByLabel('Note title',{exact:true}).fill('River counts');
  await body(p).fill('Forty people answered.');
  await button(p,'Save to workspace').click();
  await expect(p.getByText('Saved revision 1',{exact:true})).toBeVisible();
  return async(browser:Browser)=>{
    const other=await browser.newPage();
    await other.goto(p.url());
    await other.getByLabel('Username').fill(handle);
    await other.getByLabel('Passphrase',{exact:true}).fill(password);
    await button(other,'Sign in').click();
    await expect(body(other)).toHaveValue('Forty people answered.');
    return other;
  };
}
async function state(p:Page):Promise<Account> {
  const response=await p.request.post('/api/carry',{headers:{'x-carry':'v1'},data:{action:'read'}});
  expect(response.ok()).toBe(true);
  return (await response.json() as Reply).data!;
}
async function propose(p:Page,warning=false) {
  await button(p,'Note options').click();
  await button(p,'Review & proposals').click();
  await button(p,'Prepare a proposal').click();
  if(warning) await p.getByLabel('What needs review?').selectOption('warning');
  await p.getByLabel('Summary').fill('Check participation');
  if(warning) await p.getByLabel('What to check').fill('Compare the signed sheet and the written total.');
  else await p.getByLabel('Proposed text').fill('Forty students answered.');
  await button(p,'Prepare for review').click();
  await expect(dialog(p).getByRole('heading',{name:'Check participation'})).toBeVisible();
}
test('defer a warning, archive the alert and open the same result after resolution on another device',async({page:p,browser})=>{
  const signIn=await open(p);
  await propose(p,true);
  await button(p,'Mark read').click();
  await expect(button(p,'Mark read')).toHaveCount(0);
  await button(p,'Dismiss alert').click();
  await expect(button(p,'Return to alerts')).toBeVisible();
  await button(p,'Archive alert').click();
  await expect(button(p,'Archive alert')).toHaveCount(0);
  await button(p,'Defer').click();
  await expect(dialog(p).getByRole('status')).toContainText('Deferred');
  await button(p,'Back to Review').click();
  await expect(dialog(p).getByRole('button',{name:'Review 1'})).toHaveAttribute('aria-current','page');
  await button(p,'Archive 1').click();
  const other=await signIn(browser);
  try {
    await button(other,'Review 1').click();
    await dialog(other).getByRole('button',{name:/Check participation/}).click();
    await button(other,'Acknowledge warning').click();
    await expect(dialog(other).getByRole('status')).toContainText('Completed');
    await p.bringToFront();
    const row=dialog(p).getByRole('button',{name:/Check participation/});
    await expect(row).toContainText('Completed',{timeout:16000});
    await row.click();
    await expect(dialog(p).getByText('Acknowledged evidence warning',{exact:true})).toHaveCount(1);
    await expect(button(p,'Acknowledge warning')).toHaveCount(0);
    await button(p,'Back to Archive').click();
    await expect(button(p,'Archive 1')).toHaveAttribute('aria-current','page');
    await button(p,'Results 1').click();
    await expect(row).toHaveCount(1);
    const account=await state(p);
    const decision=account.library!.decisions![0];
    expect(decision.notice).toBe('archived');
    expect(account.library!.activity.filter(a=>a.decision===decision.id&&a.label.startsWith('Acknowledged'))).toHaveLength(1);
  } finally {await other.close();}
});

test('read a precise source, edit a proposal, approve, apply and undo from Activity on a narrow screen',async({page:p})=>{
  await p.setViewportSize({width:390,height:844});
  await open(p);
  await propose(p);
  await button(p,'Source · River counts · Revision 1').click();
  await expect(dialog(p).getByText('Forty people answered.',{exact:true})).toBeVisible();
  await button(p,'Back to decision').click();
  await button(p,'Edit proposal').click();
  await p.getByLabel('Proposed text').fill('Forty readers answered.');
  await button(p,'Replace proposal').click();
  await expect(dialog(p).getByRole('status')).toContainText('Proposal 2');
  expect(await dialog(p).evaluate(d=>d.scrollWidth<=d.clientWidth)).toBe(true);
  if(process.env.CARRY_QA_ART) await p.screenshot({path:'tmp/m2/decision-phone.png'});
  const check=await new AxeBuilder({page:p}).include('[role="dialog"]').withTags(['wcag2a','wcag2aa']).analyze();
  expect(check.violations.map(v=>v.id)).toEqual([]);
  await button(p,'Approve this version').click();
  await expect(button(p,'Apply approved edit')).toBeVisible();
  expect((await state(p)).notes[0].revision).toBe(1);
  await button(p,'Apply approved edit').click();
  await expect(dialog(p).getByRole('status')).toContainText('Completed');
  await button(p,'Close').click();
  await expect(body(p)).toHaveValue('Forty readers answered.');
  const project=(await state(p)).spaces[0].id;
  await p.goto('/app?space='+project);
  await button(p,'Activity').click();
  await button(p,'Applied approved paragraph').click();
  await button(p,'Undo change').click();
  await expect(dialog(p).getByRole('status')).toContainText('Reversed');
  const data=await state(p);
  expect(data.notes[0].revision).toBe(3);
  expect(data.notes[0].blocks[0].text).toBe('Forty people answered.');
});

test('withdrawing approval offline survives a reconnect without applying the proposed edit',async({page:p})=>{
  await open(p);
  await propose(p);
  await button(p,'Approve this version').click();
  await expect(button(p,'Apply approved edit')).toBeVisible();
  await p.context().setOffline(true);
  await button(p,'Withdraw').click();
  await expect(dialog(p).getByText(/Withdrawal saved on this browser/)).toBeVisible();
  await expect(button(p,'Apply approved edit')).toBeDisabled();
  await p.context().setOffline(false);
  await expect(dialog(p).getByText(/Withdrawal saved on this browser/)).toHaveCount(0,{timeout:16000});
  await expect(dialog(p).getByRole('status')).toContainText('Withdrawn',{timeout:16000});
  await p.reload();
  await expect(body(p)).toHaveValue('Forty people answered.');
  const d=(await state(p)).library!.decisions![0];
  expect(d.state).toBe('withdrawn');
  expect(d.history.filter(e=>e.state==='withdrawn')).toHaveLength(1);
});
