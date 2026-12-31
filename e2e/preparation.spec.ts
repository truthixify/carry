import { expect,test,type Page } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import { browserService } from '../tests/browser-service';
import { preparation,form,ready } from '../tests/preparation-journey';
import { click,dialogue,panel,enter } from '../tests/sharing-journey';
import { state } from '../tests/evidence-journey';
import { select } from '../tests/navigation-journey';

async function check(p:Page,name:string) {
  for(const width of [320,390,820]) {
    await p.setViewportSize({width,height:844});
    expect(await panel(p).evaluate(el=>el.scrollWidth<=el.clientWidth+1)).toBe(true);
    if(name==='plan-form'&&width<=390) {
      const start=await select(p,'Prepare').boundingBox(),duration=await select(p,'Session length').boundingBox();
      expect(start!.y).toBeGreaterThan(duration!.y+duration!.height);
      expect(start!.width).toBeGreaterThan(210);
    }
    if(width===390&&process.env.CARRY_QA_ART&&p.context().browser()?.browserType().name()==='chromium')
      await p.screenshot({path:'tmp/m2/'+name+'.png'});
  }
  const issues=await new AxeBuilder({page:p}).include('[role="dialog"]').withTags(['wcag2a','wcag2aa','wcag21aa']).analyze();
  expect(issues.violations.map(i=>[i.id,i.nodes.map(n=>n.target)])).toEqual([]);
  await p.setViewportSize({width:1280,height:900});
}
test('one approved brief, closed tab, prepared session, source passage and reversible review',async({browser})=>{
  const {db,folder,baseURL,close}=await browserService();
  const context=await browser.newContext({baseURL});
  try {
    const p=await context.newPage();
    const {file,dispatch}=await preparation(p,db,folder);
    await p.reload();
    await click(p,'Work sessions');
    await expect(panel(p)).toContainText('Simulation');
    await click(p,'Enable scheduling');
    await form(p,file);
    await check(p,'plan-form');
    await click(p,'Request preparation');
    await expect(panel(p)).toContainText('Waiting for a worker');
    await p.close();
    expect(await dispatch()).toEqual('review');
    expect(await dispatch()).toEqual('idle');
    const q=await context.newPage();
    await q.goto('/app');
    await ready(q);
    await click(q,'Return to review');
    await expect(dialogue(q,'Keep plan')).toBeEnabled();
    await check(q,'plan-detail');
    await panel(q).locator('summary').click();
    await expect(panel(q)).toContainText('Attempt 1 · committed');
    await expect(panel(q)).toContainText('ms CPU');
    await click(q,'Open source passage');
    await expect(panel(q).locator('mark')).toHaveText('Report due 18 March 2037.');
    await click(q,'Close');
    const other=await browser.newPage({baseURL});
    await enter(other);
    await expect(other.getByRole('button',{name:'Work sessions'})).toHaveCount(0);
    expect((await state(other)).library?.schedule).toBeUndefined();
    await other.close();
  } finally {await context.close();await close();}
});
test('cancel, quota hold and manual retry never run a cancelled session',async({browser})=>{
  const {db,folder,baseURL,close}=await browserService();
  const p=await browser.newPage({baseURL});
  try {
    const {file,dispatch,worker}=await preparation(p,db,folder);
    await p.reload();
    await click(p,'Work sessions');
    await click(p,'Enable scheduling');
    await form(p,file);
    await select(p,'Prepare').selectOption('later');
    const date=new Date(Date.now()+600000);
    await p.locator('input[type=datetime-local]').fill(new Date(date.getTime()-date.getTimezoneOffset()*60000).toISOString().slice(0,16));
    await click(p,'Schedule preparation');
    await expect(panel(p)).toContainText('Waiting for a worker');
    expect(await dispatch()).toEqual('waiting');
    await click(p,'Cancel preparation');
    await expect(panel(p)).toContainText('Cancelled by you');
    await click(p,'All sessions');
    await form(p,file);
    await click(p,'Request preparation');
    await expect(panel(p)).toContainText('Waiting for a worker');
    worker.prepare=async()=>'capacity';
    expect(await dispatch()).toBe('capacity');
    await click(p,'Refresh status');
    await expect(panel(p)).toContainText('resource limit');
    worker.prepare=async()=>'ready';
    expect(await dispatch()).toBe('idle');
    await click(p,'Retry preparation');
    await expect(panel(p)).toContainText('Waiting for a new attempt');
    expect(await dispatch()).toBe('review');
    await click(p,'Refresh status');
    await click(p,'Dismiss');
    await expect(panel(p)).toContainText('Dismissed the session plan');
    await click(p,'All sessions');
    await click(p,'Turn off scheduling');
    await expect(panel(p)).toContainText('Scheduling off');
    const jobs=(await state(p)).library!.schedule!.jobs;
    expect(jobs.map(j=>j.state)).toEqual(['finished','cancelled']);
    expect(jobs.map(j=>j.attempts.length)).toEqual([2,0]);
  } finally {await p.close();await close();}
});
