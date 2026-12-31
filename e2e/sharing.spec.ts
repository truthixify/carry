import { test,expect,type Page } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import { accept,begin,click,dialogue,enter,feedback,invite,openAddress,panel,preview,quote } from '../tests/sharing-journey';
import { sharedSheet } from '../tests/shared-paper-journey';
import { state } from '../tests/evidence-journey';

async function phone(p:Page,file:string) {
  await p.setViewportSize({width:390,height:844});
  await expect.poll(()=>panel(p).evaluate(e=>e.scrollWidth<=e.clientWidth)).toBe(true);
  const check=await new AxeBuilder({page:p}).include('[role="dialog"]').withTags(['wcag2a','wcag2aa']).analyze();
  expect(check.violations.map(x=>x.id)).toEqual([]);
  if(test.info().project.name==='chromium'&&process.env.CARRY_QA_ART)
    await p.screenshot({path:'tmp/m2/'+file+'.png'});
}
test('quote a supervisor, reply, resolve, reopen and attach the thread to a new selection without inviting anyone',async({page:p})=>{
  await begin(p);await feedback(p);await quote(p);
  await p.getByLabel('Attribution').fill('Field supervisor');
  await p.getByLabel('Original source').fill('Margin of the marked draft');
  await p.getByRole('textbox',{name:'Question',exact:true}).fill('At what time?');
  await phone(p,'pasted-feedback');
  await dialogue(p,'Attach question').click();
  await expect(panel(p)).toContainText('Field supervisor · Pasted feedback');
  await p.getByLabel('Reply',{exact:true}).fill('At sunrise.');
  await dialogue(p,'Post reply').click();
  await expect(panel(p)).toContainText('At sunrise.');
  await dialogue(p,'Resolve question').click();
  await dialogue(p,'Reopen question').click();
  await dialogue(p,'Reattach').click();
  await dialogue(p,'Use full paragraph').click();
  await dialogue(p,'Confirm new passage').click();
  await expect(panel(p).locator('blockquote').first()).toHaveText('The first reading was clear.');
  await click(p,'Close');
  await p.reload();await feedback(p);
  await expect(panel(p)).toContainText('Open question');
  await expect(panel(p)).toContainText('At sunrise.');
  await dialogue(p,'All feedback').click();
  await dialogue(p,'Sent').click();
  await expect(panel(p)).toContainText('You haven’t invited anyone.');
});

test('owner previews a single note and an editor accepts, comments and changes its paragraph in another account',async({page:p,browser})=>{
  const ctx=await browser.newContext({baseURL:new URL(test.info().project.use.baseURL!).origin});
  const q=await ctx.newPage();
  try {
    await begin(p);await feedback(p);await enter(q);
    const address=await openAddress(q);
    await preview(p,address);
    await phone(p,'invitation-preview');
    await expect(dialogue(q,'Accept')).toHaveCount(0);
    await invite(p);await accept(q);
    await quote(q);
    await expect(panel(q).getByLabel('Attribution')).toHaveCount(0);
    await q.getByRole('textbox',{name:'Question',exact:true}).fill('When exactly?');
    await dialogue(q,'Attach question').click();
    await expect(panel(q)).toContainText('Member ·');
    await dialogue(q,'Edit paragraph').click();
    await q.getByLabel('Proposed paragraph').fill('The first reading was clear at noon.');
    await dialogue(q,'Send edit').click();
    await expect(panel(q)).toContainText('Paragraph saved.');
    await expect.poll(async()=> (await state(p)).notes[0].revision).toBe(2);
    await dialogue(p,'Close').click();
    await expect(p.getByLabel('Note text',{exact:true})).toHaveValue('The first reading was clear at noon.');
    expect((await state(q)).notes).toHaveLength(0);
  } finally {await ctx.close();}
});

test('removing an editor with an unsent draft clears the shared note and allows recovery of their words only',async({page:p,browser})=>{
  const ctx=await browser.newContext({baseURL:new URL(test.info().project.use.baseURL!).origin});
  const q=await ctx.newPage();
  try {
    await begin(p);await feedback(p);await enter(q);
    await preview(p,await openAddress(q));
    await invite(p);await accept(q);
    await dialogue(q,'Edit paragraph').click();
    await ctx.setOffline(true);
    await q.getByLabel('Proposed paragraph').fill('I counted twice.');
    await expect(panel(q)).toContainText('Saved on this device');
    await dialogue(q,'Keep on this device').click();
    await dialogue(p,'Refresh invitations').click();
    await dialogue(p,'Remove access').click();
    await dialogue(p,'Confirm remove access').click();
    await expect(panel(p)).toContainText('Access removed.');
    await ctx.setOffline(false);
    await q.reload();
    await openAddress(q);
    await expect(q.getByLabel('Your unsent words')).toHaveValue('I counted twice.');
    await dialogue(q,'Send saved edit').click();
    await expect(panel(q)).toContainText('Access ended or changed.');
    await expect(panel(q)).not.toContainText('The first reading');
    await expect(q.getByLabel('Your unsent words')).toHaveValue('I counted twice.');
    expect((await state(p)).notes[0].revision).toBe(1);
    await dialogue(q,'Discard draft').click();
    await expect(q.getByLabel('Your unsent words')).toHaveCount(0);
  } finally {await ctx.close();}
});

test('an open photo disappears for a viewer when its sheet is removed and returns after restore',async({page,browser})=>{
  const other=await browser.newContext({baseURL:test.info().project.use.baseURL});
  try {
    const viewer=await other.newPage();
    await begin(page);
    await enter(viewer);
    await sharedSheet(page,viewer);
  } finally {await other.close();}
});
