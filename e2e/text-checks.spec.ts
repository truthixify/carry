import {expect,test,type Page} from '@playwright/test';
import {AxeBuilder} from '@axe-core/playwright';
import { browserService } from '../tests/browser-service';
import {randomUUID} from 'node:crypto';
import {runLedger,type Ledger} from '../scripts/worker-ledger';
import {simulatedCounter} from '../scripts/count-process';
import {dispatchCount} from '../scripts/dispatch-count';

const button=(page:Page,name:string)=>page.getByRole('button',{name,exact:true});
const options=(page:Page)=>page.getByRole('button',{name:/Account & devices/}).click();

// Each browser needs an independent service database shared only with its
// private operator process. Don't add a test switch to the account endpoint.
test('opt-in text counts survive a closed tab and stay with the correct owner and revision',async({browser})=>{
  test.setTimeout(70000);
  const {db,folder,baseURL,close}=await browserService();
  const ledger:Ledger=async command=>runLedger(db,command);
  const limit={slots:2,perWorkerCents:5,totalCents:10,until:Date.now()+300000};
  const worker=simulatedCounter(folder);
  try {
    async function create(text:string) {
      const context=await browser.newContext({baseURL});
      const page=await context.newPage();
      await page.goto('/signup');
      await page.getByLabel('Username').fill('wetland-'+randomUUID().slice(0,10));
      await page.getByLabel('Passphrase',{exact:true}).fill(randomUUID());
      await button(page,'Create account').click();
      await button(page,'Open workspace').click();
      const picker=page.waitForEvent('filechooser');
      await page.getByRole('main').getByRole('button',{name:'Open a file'}).click();
      await (await picker).setFiles({name:'Field notes.txt',mimeType:'text/plain',buffer:Buffer.from(text,'utf8')});
      await expect(page.getByLabel('Note title',{exact:true})).toHaveValue('Field notes');
      await expect(page.getByLabel('Note text')).toHaveValue(text);
      await button(page,'Save to workspace').click();
      await expect(page.getByText('Saved revision 1',{exact:true})).toBeVisible();
      const link=page.url();
      const read=await page.request.post('/api/carry',{headers:{'X-Carry':'v1'},data:{action:'read'}});
      expect(read.status()).toBe(200);
      const {owner}= (await read.json()).data;
      await options(page);
      await expect(page.getByText('Not connected',{exact:true})).toBeVisible();
      await expect(button(page,'Simulate text count')).toHaveCount(0);
      await ledger({action:'grant',owner,mode:'simulation',expires:limit.until});
      await page.reload();
      await options(page);
      await button(page,'Simulate text count').click();
      await expect(button(page,'Cancel count')).toBeVisible();
      return {owner,page,link,context};
    }
    const a=await create('One wren.'),b=await create('A large gray crane.');
    await a.page.close();
    await button(b.page,'Cancel count').click();
    await expect(b.page.getByText('Revision 1 · Cancelled',{exact:true})).toBeVisible();
    expect(await dispatchCount(ledger,b.owner,limit,worker)).toBe('idle');
    expect(await dispatchCount(ledger,a.owner,limit,worker)).toBe('done');
    await expect(b.page.getByText('2 words · 9 characters')).toHaveCount(0);
    await button(b.page,'Simulate text count').click();
    await expect(button(b.page,'Cancel count')).toBeVisible();
    expect(await dispatchCount(ledger,b.owner,limit,worker)).toBe('done');
    await expect(b.page.getByText('4 words · 19 characters')).toBeVisible({timeout:12000});
    await expect(b.page.getByText('2 words · 9 characters')).toHaveCount(0);
    const again=await a.context.newPage();
    await again.goto(a.link);
    await options(again);
    await expect(again.getByText('2 words · 9 characters')).toBeVisible();
    await expect(again.getByText('4 words · 19 characters')).toHaveCount(0);
    await expect(again.getByText('Simulated count',{exact:true})).toBeVisible();
    await expect(button(again,'Simulate text count')).toHaveCount(0);
    for(const width of [320,820,1280]) {
      await again.setViewportSize({width,height:800});
      expect(await again.getByRole('dialog').evaluate(el=>el.scrollWidth<=el.clientWidth+1)).toBe(true);
    }
    const report=await new AxeBuilder({page:again}).withTags(['wcag2a','wcag2aa','wcag21aa']).analyze();
    expect(report.violations.map(v=>[v.id,v.nodes.map(n=>n.target)])).toEqual([]);
    await again.keyboard.press('Escape');
    await again.getByLabel('Note text').fill('A later local sentence.');
    await options(again);
    await expect(again.getByText('Save the current note before requesting a text count.')).toBeVisible();
    await expect(button(again,'Simulate text count')).toHaveCount(0);
    await a.context.close();await b.context.close();
  } finally {await close();}
});
