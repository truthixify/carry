import { expect,test,type Page } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import { readFile,mkdir,writeFile } from 'node:fs/promises';
import { dirname,join } from 'node:path';
import { click,panel,dialogue,begin,enter } from '../tests/sharing-journey';
import { state } from '../tests/evidence-journey';
import { select } from '../tests/navigation-journey';
import { inventedFiles } from '../tests/interchange';
import { unpack } from '../lib/carry/archive';

async function check(p:Page,tag:string) {
  for(const width of [320,390,820]) {
    await p.setViewportSize({width,height:844});
    expect(await panel(p).evaluate(el=>el.scrollWidth<=el.clientWidth+1)).toBe(true);
    if(width===390&&process.env.CARRY_QA_ART&&p.context().browser()?.browserType().name()==='chromium')
      await p.screenshot({path:'tmp/m2/export-'+tag+'.png'});
  }
  const issues=await new AxeBuilder({page:p}).include('[role="dialog"]').withTags(['wcag2a','wcag2aa','wcag21aa']).analyze();
  expect(issues.violations.map(i=>[i.id,i.nodes.map(n=>n.target)])).toEqual([]);
  await p.setViewportSize({width:1280,height:900});
}
async function menu(p:Page) {
  await click(p,'Import & export');
  await expect(panel(p)).toContainText('Bring your work into Carry');
}
async function transferred(p:Page,label:string) {
  const [file]=await Promise.all([p.waitForEvent('download'),dialogue(p,label).click()]);
  expect(await file.failure()).toBeNull();
  return readFile(await file.path());
}
test('resume a nested folder after interruption and confirm an import once',async({page:p},info)=>{
  const dir=info.outputPath('Fieldwork');
  const files=inventedFiles();
  for(const [path,data] of files) {
    const target=join(dir,path);
    await mkdir(dirname(target),{recursive:true});
    await writeFile(target,data);
  }
  await enter(p);
  await menu(p);
  await check(p,'initial');
  await p.getByLabel('Import folder',{exact:true}).setInputFiles(dir);
  await expect(panel(p)).toContainText('4 files selected');
  await check(p,'files');
  let interrupted=false;
  await p.route('**/api/carry',async route=>{
    const req=route.request().postDataJSON();
    if(!interrupted&&req?.action==='portable'&&req.command.kind==='upload'&&req.command.part===1) {
      interrupted=true;return route.abort();
    }
    await route.continue();
  });
  await dialogue(p,'Review import').click();
  await expect(panel(p).getByRole('alert')).toContainText('couldn’t connect');
  expect(interrupted).toBe(true);
  expect((await state(p)).notes.length).toEqual(0);
  await p.reload();
  await menu(p);
  await dialogue(p,'Transfers').click();
  await panel(p).getByRole('button',{name:/^Fieldwork/}).click();
  await p.getByLabel('Import folder',{exact:true}).setInputFiles(dir);
  await dialogue(p,'Review import').click();
  await expect(panel(p)).toContainText('Preview mapping (4)');
  await expect(panel(p)).toContainText('Unresolved destinations');
  await expect(panel(p)).toContainText('Original only');
  await check(p,'mapping');
  await dialogue(p,'Import as new project').click();
  await expect(panel(p)).not.toBeVisible();
  const a=await state(p);
  expect(a.notes.length).toBe(3);
  expect(a.library?.files?.length).toBe(4);
  expect(a.spaces.filter(s=>s.title==='Fieldwork')).toHaveLength(1);
  const link=a.notes.flatMap(n=>n.blocks).find(b=>b.kind==='link');
  expect(a.notes.some(n=>n.id===link?.target)).toBe(true);
  await menu(p);
  await dialogue(p,'Transfers').click();
  await expect(panel(p)).toContainText('No transfers to finish');
});

test('see an actual PDF page, save a clean copy, verify a ZIP, retry and restore in another project',async({page:p})=>{
  await begin(p);
  await menu(p);
  await dialogue(p,'Export').click();
  await check(p,'choose');
  await dialogue(p,'Preview PDF').click();
  await expect(panel(p).locator('canvas')).toBeVisible({timeout:12000});
  await expect(panel(p)).toContainText('Page 1 of 1');
  const variation=await panel(p).locator('canvas').evaluate((c:HTMLCanvasElement)=>{
    const pixels=c.getContext('2d')!.getImageData(0,0,c.width,c.height).data;
    return pixels.filter((a,i)=>i%4===0&&a<150).length;
  });
  expect(variation).toBeGreaterThan(200);
  await check(p,'preview');
  await dialogue(p,'Enlarge PDF').click();
  expect(await panel(p).locator('.print-page').evaluate(el=>el.scrollWidth>el.clientWidth)).toBe(true);
  await check(p,'zoom');
  await dialogue(p,'Fit PDF to width').click();
  const data=await transferred(p,'Download PDF');
  expect(data.subarray(0,5).toString()).toBe('%PDF-');
  await dialogue(p,'Export').click();
  await panel(p).getByRole('button',{name:/Editable ZIP/}).click();
  await p.getByLabel('Include earlier revisions').check();
  await dialogue(p,'Review editable copy').click();
  await expect(panel(p)).toContainText('Earlier revisions');
  await check(p,'archive');
  const zip=await transferred(p,'Download ZIP');
  const items=await unpack(zip);
  const manifest=JSON.parse(items.get('manifest.json')!.toString());
  expect(manifest.notes).toHaveLength(1);
  expect(items.get(manifest.notes[0].versions[0].markdown.path)?.toString()).toContain('The first reading was clear.');
  const again=await transferred(p,'Retry download');
  expect(again.equals(zip)).toBe(true);
  await dialogue(p,'Remove temporary copy').click();
  await expect(panel(p)).toContainText('Submission PDF');
  await dialogue(p,'Import').click();
  const a=await state(p);
  await p.getByLabel('Import files',{exact:true}).setInputFiles({name:'Riverside.zip',mimeType:'application/zip',buffer:zip});
  await p.getByLabel('New project name').fill(a.spaces[0].title);
  await dialogue(p,'Review import').click();
  await expect(panel(p)).toContainText(a.spaces[0].title+' (2)');
  await dialogue(p,'Import as new project').click();
  await expect(panel(p)).not.toBeVisible();
  const b=await state(p);
  expect(b.notes).toHaveLength(2);
  expect(new Set(b.notes.map(n=>n.space)).size).toBe(2);
  expect(b.notes.every(n=>n.blocks[0].text==='The first reading was clear.')).toBe(true);
  await menu(p);
  await dialogue(p,'Transfers').click();
  // An import into another project leaves the first document's reviewed PDF valid.
  await expect(panel(p).locator('.portable-row')).toHaveCount(1);
  await panel(p).getByRole('button',{name:/^Riverside notes\.pdf/}).click();
  expect((await transferred(p,'Download PDF')).equals(data)).toBe(true);
  await dialogue(p,'Remove temporary copy').click();
  await expect(panel(p)).toContainText('No transfers to finish');
});

test('change a revision selection, cancel import and prevent stale exports following a new edit',async({page:p})=>{
  await begin(p);
  await menu(p);
  await dialogue(p,'Export').click();
  await select(p,'Contents').selectOption({label:'Riverside notes'});
  const rev=p.getByLabel('Saved revision',{exact:true});
  await rev.fill('5');
  await expect(dialogue(p,'Preview PDF')).toBeDisabled();
  await rev.fill('1');
  await dialogue(p,'Preview PDF').click();
  await expect(panel(p).locator('canvas')).toBeVisible({timeout:12000});
  await dialogue(p,'Import').click();
  await p.getByLabel('Import files',{exact:true}).setInputFiles({name:'Note.md',mimeType:'text/markdown',buffer:Buffer.from('# Station')});
  await dialogue(p,'Review import').click();
  await dialogue(p,'Cancel import').click();
  await expect(panel(p)).toContainText('Submission PDF');
  await dialogue(p,'Close').click();
  await p.getByLabel('Note text',{exact:true}).fill('Final reading.');
  await click(p,'Save to workspace');
  await expect(p.getByText('Saved revision 2',{exact:true})).toBeVisible();
  await menu(p);
  await dialogue(p,'Transfers').click();
  await expect(panel(p)).toContainText('No transfers to finish');
  expect((await state(p)).notes).toHaveLength(1);
});
