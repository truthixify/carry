import { randomBytes } from 'node:crypto';
import { test,expect } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import { button, state, changeSample, evidenceDraft } from '../tests/evidence-journey';

const account=()=>({handle:'claim-'+randomBytes(6).toString('hex'),password:randomBytes(20).toString('hex')});
test('a newer source arrives before save, a different browser compares and re-cites just the two digits',async({page:p,browser,browserName})=>{
  const draft=await evidenceDraft(p,account());
  const other=await draft.second(browser);
  try {
    await changeSample(other);
    await draft.save();
    const current=await state(p);
    expect(current.notes[0].blocks[1].text).toBe('Counted 40 responses at noon.');
    expect(current.library!.decisions!.length).toBe(1);
    await other.reload();
    await button(other,'Review evidence change').click();
    const panel=other.getByRole('dialog');
    await expect(panel).toContainText('Viewed 101 · At save 102');
    await expect(panel.locator('.evidence-pair p')).toHaveText(['40','38']);
    await other.setViewportSize({width:390,height:844});
    expect(await panel.evaluate(el=>el.scrollWidth<=el.clientWidth)).toBe(true);
    const issues=await new AxeBuilder({page:other}).include('[role="dialog"]').withTags(['wcag2a','wcag2aa']).analyze();
    expect(issues.violations.map(i=>i.id)).toEqual([]);
    if(browserName==='chromium'&&process.env.CARRY_QA_ART) await other.screenshot({path:'tmp/m2/evidence-phone.png'});
    await button(other,'Edit and re-cite').click();
    await other.getByLabel('Replacement wording').fill('38');
    await button(other,'Save and re-cite').click();
    await expect(panel).toContainText('Edited and re-cited passage');
    await p.reload();
    await expect(p.getByRole('textbox',{name:'Paragraph 2',exact:true})).toHaveValue('Counted 38 responses at noon.');
    const saved=await state(p);
    expect(saved.notes[0].revision).toBe(3);
    expect(saved.library!.claims![0].state).toBe('valid');
    expect(saved.library!.claims![0].source.revision).toBe('102');
    expect(saved.library!.decisions!.map(d=>d.state)).toEqual(['completed']);
  } finally {await other.context().close();}
});

test('keep a historical reading with an explanation, defer a different value and recover after reopening',async({page:p})=>{
  const draft=await evidenceDraft(p,account());
  await draft.save();
  await changeSample(p);await p.reload();
  await button(p,'Review evidence change').click();
  await button(p,'Keep wording').click();
  await p.getByLabel('Why keep these words?').fill('This reports the earlier visit.');
  await button(p,'Keep with explanation').click();
  await expect(p.getByRole('dialog')).toContainText('This reports the earlier visit.');
  await changeSample(p,'corrected');await p.reload();
  await button(p,'Review evidence change').click();
  await expect(p.locator('.evidence-pair p')).toHaveText(['40','36']);
  await button(p,'Defer').click();
  await expect(p.getByRole('dialog')).toContainText('Deferred');
  await p.reload();
  await button(p,'Review evidence change').click();
  const after=await state(p);
  expect(after.library!.decisions!.map(x=>x.state).sort()).toEqual(['completed','deferred']);
  expect(after.notes[0].revision).toBe(2);
  await button(p,'Remove citation').click();
  await button(p,'Confirm removal').click();
  await expect(p.getByRole('dialog')).toContainText('The text is unchanged.');
  expect((await state(p)).notes[0].blocks[1].text).toBe('Counted 40 responses at noon.');
});
