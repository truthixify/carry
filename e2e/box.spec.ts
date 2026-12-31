import { randomBytes } from 'node:crypto';
import { test, expect, type Page } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import type { Account, Reply } from '../lib/carry/contract';

const button=(page:Page,name:string)=>page.getByRole('button',{name,exact:true});
const dialog=(page:Page)=>page.getByRole('dialog');
async function read(page:Page):Promise<Account> {
  const response=await page.request.post('/api/carry',{headers:{'x-carry':'v1'},data:{action:'read'}});
  expect(response.status()).toBe(200);
  return (await response.json() as Reply).data!;
}
async function open(page:Page) {
  await page.goto('/signup');
  await page.getByLabel('Username').fill('course-'+randomBytes(6).toString('hex'));
  await page.getByLabel('Passphrase',{exact:true}).fill(randomBytes(20).toString('hex'));
  await button(page,'Create account').click();
  await button(page,'Open workspace').click();
  await page.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await page.getByLabel('Note title',{exact:true}).fill('Survey');
  await page.getByLabel('Note text',{exact:true}).fill('We received 40 responses.');
  await button(page,'Save to workspace').click();
  await expect(page.getByText('Saved revision 1',{exact:true})).toBeVisible();
  await button(page,'Note options').click();
  await dialog(page).getByRole('button',{name:'Files & sources'}).click();
  await page.locator('.box-sources>summary').click();
  await expect(dialog(page)).toContainText('No live Box account is connected.');
  await button(page,'Choose Box source').click();
  await page.getByRole('combobox',{name:'Box account',exact:true}).selectOption('field');
  await expect(dialog(page)).toContainText('root_readwrite');
  await page.getByLabel('Intended use').fill('Compare survey counts');
  await page.getByRole('checkbox',{name:/Allow separate copies/}).check();
  await button(page,'Import sample file').click();
  await expect(dialog(page)).toContainText('Imported revision 101.');
}
test('sample source follows a rename and reordered data without losing the old row key',async({page})=>{
  await open(page);
  await page.getByText('Simulate a provider change').click();
  for(const [choice,result] of [['renamed','Renamed to Field counts.csv.'],['revised','Updated from revision 101 to 102.']]) {
    await page.getByRole('combobox',{name:'Sample change',exact:true}).selectOption(choice);
    await button(page,'Change sample').click();
    await expect(button(page,'Change sample')).toBeDisabled();
    await button(page,'Refresh file').click();
    await expect(dialog(page)).toContainText(result);
  }
  await dialog(page).getByRole('button',{name:/Field counts.csv.*Revision 102/}).click();
  await button(page,'Compare revisions').click();
  await expect(dialog(page).getByText('40 → 38',{exact:true})).toBeVisible();
  await expect(dialog(page).locator('.file-changes strong')).toHaveText('West');
  await expect(dialog(page)).toContainText('Responses.csv · Revision 101');
  await expect(dialog(page)).toContainText('Field counts.csv · Revision 102');
  expect((await read(page)).notes[0].revision).toBe(1);
});

test('review, approve and verify one separate sample copy on a phone',async({page,browserName})=>{
  await page.setViewportSize({width:390,height:844});
  await open(page);
  await button(page,'Export a copy').click();
  await page.getByLabel('Copy name').fill('Reading handout');
  await expect(page.getByRole('combobox',{name:'Saved note',exact:true})).toHaveValue((await read(page)).notes[0].id);
  expect(await dialog(page).evaluate(el=>el.scrollWidth<=el.clientWidth)).toBe(true);
  const issues=await new AxeBuilder({page}).include('[role="dialog"]').withTags(['wcag2a','wcag2aa']).analyze();
  expect(issues.violations.map(i=>i.id)).toEqual([]);
  if(process.env.CARRY_QA_ART&&browserName==='chromium') await page.screenshot({path:'tmp/m2/box-choice-phone.png'});
  await button(page,'Preview copy').click();
  await expect(dialog(page)).toContainText('Reading handout');
  await expect(dialog(page)).toContainText('We received 40 responses.');
  await expect(dialog(page)).toContainText('folder 71001');
  await expect(dialog(page)).toContainText('Simulation only.');
  await expect(button(page,'Create sample copy')).toHaveCount(0);
  if(process.env.CARRY_QA_ART&&browserName==='chromium') await page.screenshot({path:'tmp/m2/box-review-phone.png'});
  await button(page,'Approve this version').click();
  await button(page,'Create sample copy').click();
  await expect(dialog(page)).toContainText('Verified the sample copy locally.');
  await expect(button(page,'Create sample copy')).toHaveCount(0);
  const state=await read(page);
  expect(state.library!.files![0].revision).toBe('101');
  expect(state.library!.decisions!.map(d=>d.state)).toEqual(['completed']);
  expect(state.notes[0].revision).toBe(1);
});

test('removing one simulated account clears its own files, future search and scopes',async({page})=>{
  await open(page);
  await button(page,'Choose Box source').click();
  await page.getByRole('combobox',{name:'Box account',exact:true}).selectOption('lab');
  await page.getByLabel('Intended use').fill('Compare the other section');
  await button(page,'Import sample file').click();
  const field=page.getByRole('region',{name:'Field course · Box sample'});
  const lab=page.getByRole('region',{name:'Lab group · Box sample'});
  await expect(lab).toContainText('No exports');
  await expect(page.locator('.source-row')).toHaveCount(2);
  await field.getByRole('button',{name:'Remove connection'}).click();
  await field.getByRole('button',{name:'Confirm removal'}).click();
  await expect(field).toHaveCount(0);
  await expect(lab).toBeVisible();
  await expect(page.locator('.source-row')).toHaveCount(1);
  const search=page.getByRole('searchbox',{name:'Search files in this project'});
  await search.fill('40');
  await expect(dialog(page)).toContainText('No matching files');
  await search.fill('72');
  await expect(page.locator('.source-row')).toHaveCount(1);
  await expect(page.locator('.source-row')).toContainText('72');
});

test('only the exact approved package reaches the simulated folder after preview',async({page})=>{
  await open(page);
  await button(page,'Close').click();
  await button(page,'Import & export').click();
  await button(page,'Export').click();
  await dialog(page).getByRole('button',{name:/Editable ZIP/}).click();
  await button(page,'Review editable copy').click();
  await expect(dialog(page)).toContainText('This simulation stays in Carry.');
  await button(page,'Review sample file copy').click();
  await expect(dialog(page)).toContainText('Simulation only.');
  await expect(dialog(page)).toContainText('.zip');
  await expect(dialog(page)).toContainText('folder 71001');
  await expect(dialog(page)).toContainText('SHA-256');
  await expect(button(page,'Create sample copy')).toHaveCount(0);
  const item=(await read(page)).library!.decisions?.find(d=>d.box?.portable);
  expect(item?.box?.portable?.kind).toEqual('editable');
  expect(item?.state).toEqual('open');
  await button(page,'Approve this version').click();
  await button(page,'Create sample copy').click();
  await expect(dialog(page)).toContainText('Verified the sample copy locally.');
  const result=(await read(page)).library!.decisions?.find(d=>d.id===item?.id);
  expect(result?.box?.portable?.digest).toEqual(item?.box?.portable?.digest);
  expect(result?.state).toBe('completed');
});

