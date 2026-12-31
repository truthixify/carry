import {test,expect,type Page} from '@playwright/test';
import {begin,click,feedback,dialogue,panel,quote,enter,openAddress,preview,invite,accept} from '../tests/sharing-journey';
import {state} from '../tests/evidence-journey';
import {fieldFiles} from '../tests/source-files';

const paper=(p:Page)=>p.getByLabel('Note text',{exact:true});
const pane=(p:Page)=>p.getByRole('complementary',{name:'Reference pane'});
const divider=(p:Page)=>p.getByRole('separator',{name:'Resize reference pane'});
async function pin(p:Page,name:string,mimeType:string,buffer:Buffer) {
  await p.locator('#desk-writing').drop({files:{name,mimeType,buffer}});
  await expect(panel(p)).toContainText(name);
  const before=await state(p);
  expect(before.library?.files?.some(f=>f.name===name)??false).toBe(false);
  await dialogue(p,'Save original').click();
  await dialogue(p,'Read beside note').click({timeout:20000});
  await expect(pane(p)).toContainText(name+' · Revision 1');
}
async function select(p:Page,at:number,n:number) {
  await paper(p).focus();
  await paper(p).evaluate((node,[start,end])=>{
    (node as HTMLTextAreaElement).setSelectionRange(start,end);
  },[at,at+n]);
  await expect.poll(()=>range(p)).toEqual([at,at+n]);
}
const range=(p:Page)=>paper(p).evaluate(e=>[(e as HTMLTextAreaElement).selectionStart,(e as HTMLTextAreaElement).selectionEnd]);

test('two tabs retain independent edits, selections, source revisions and keyboard sizes',async({page:p})=>{
  await begin(p);
  const files=await fieldFiles();
  await pin(p,'assignment.pdf','application/pdf',files['assignment.pdf']);
  await expect(pane(p)).toContainText('West bank');
  await divider(p).press('ArrowLeft');
  await expect(divider(p)).toHaveAttribute('aria-valuenow','43');
  const other=await p.context().newPage();
  await other.goto(p.url());
  await expect(paper(other)).toBeVisible();
  await pin(other,'results.csv','text/csv',files['results.csv']);
  await expect(pane(other)).toContainText('Shallow');
  await paper(other).fill('§3.3 · Twelve swans');
  await select(other,7,6);
  await p.bringToFront();
  await paper(p).fill('§3.2 · North bank');
  await select(p,7,5);
  await p.getByRole('main').getByRole('button',{name:'All notes',exact:true}).click();
  await p.goBack();
  await expect(paper(p)).toHaveValue('§3.2 · North bank');
  await expect.poll(()=>range(p)).toEqual([7,12]);
  await p.goForward();
  await expect(paper(p)).toHaveCount(0);
  await p.goBack();await p.reload();
  await expect(pane(p)).toContainText('West bank');
  await expect(divider(p)).toHaveAttribute('aria-valuenow','43');
  await expect.poll(()=>range(p)).toEqual([7,12]);
  await divider(p).press('Enter');
  await expect(p.getByRole('button',{name:'Open reference pane'})).toBeFocused();
  await p.close();
  await other.bringToFront();await other.reload();
  await expect(paper(other)).toHaveValue('§3.3 · Twelve swans');
  await expect.poll(()=>range(other)).toEqual([7,13]);
  await expect(pane(other)).toContainText('Shallow');
  await other.setViewportSize({width:360,height:790});
  await expect(divider(other)).toHaveAttribute('aria-orientation','horizontal');
  await expect.poll(()=>other.evaluate(()=>document.documentElement.scrollWidth)).toBeLessThanOrEqual(360);
  expect((await state(other)).notes[0].revision).toBe(1);
  await other.close();
});

test('revision and question links survive login, refresh and enforced account boundaries',async({page:p,browser})=>{
  const u=await begin(p);
  const address=p.url();
  await feedback(p);await quote(p);
  await p.getByLabel('Attribution').fill('Tutor');
  await p.getByLabel('Original source').fill('Paper');
  await p.getByRole('textbox',{name:'Question',exact:true}).fill('Which month was the reading?');
  await dialogue(p,'Attach question').click();
  const question=await panel(p).getByRole('link',{name:'Link to question'}).getAttribute('href');
  expect(question).toMatch(/\?question=/);
  await dialogue(p,'Close').click();
  await paper(p).fill('A second reading.');
  await click(p,'Save to workspace');
  await expect(p.getByText('Saved revision 2',{exact:true})).toBeVisible();
  await p.goto(address+'?revision=1');
  await expect(panel(p).locator('details[open]')).toContainText('The first reading was clear.');
  await expect(panel(p).getByRole('link',{name:'Link to revision 1'})).toHaveAttribute('href',new URL(address).pathname+'?revision=1');
  await dialogue(p,'Close').click();
  await expect(p).toHaveURL(address);
  const elsewhere=await browser.newPage({baseURL:new URL(address).origin});
  try {
    await elsewhere.goto(question!);
    await elsewhere.getByLabel('Username').fill(u.handle);
    await elsewhere.getByLabel('Passphrase',{exact:true}).fill(u.password);
    await click(elsewhere,'Sign in');
    await expect(panel(elsewhere)).toContainText('Which month was the reading?');
    await elsewhere.reload();
    await expect(panel(elsewhere).locator('.discussion')).toBeFocused();
    await expect(elsewhere).toHaveURL(new URL(question!,address).href);
    await dialogue(elsewhere,'Close').click();
    await expect(elsewhere).toHaveURL(address);
  } finally {await elsewhere.close();}
  const stranger=await browser.newPage({baseURL:new URL(address).origin});
  try {
    await enter(stranger);
    await stranger.goto(question!);
    await expect(panel(stranger)).toContainText('unavailable for this account');
    await expect(stranger.locator('body')).not.toContainText('Which month was the reading?');
    expect((await state(stranger)).notes).toHaveLength(0);
  } finally {await stranger.close();}
});

test('a joined reviewer can return to a question without receiving a copy of the note',async({page:p,browser})=>{
  await begin(p);
  const other=await browser.newPage({baseURL:new URL(p.url()).origin});
  try {
    await enter(other);const address=await openAddress(other);
    await feedback(p);await preview(p,address);await invite(p);await accept(other);
    await quote(other);
    await other.getByRole('textbox',{name:'Question',exact:true}).fill('Which instrument?');
    await dialogue(other,'Attach question').click();
    const link=await panel(other).getByRole('link',{name:'Link to question'}).getAttribute('href');
    await other.goto(link!);
    await expect(panel(other).locator('.discussion')).toContainText('Which instrument?');
    await p.goto(link!);
    await expect(panel(p).locator('.discussion')).toContainText('Which instrument?');
    expect((await state(other)).notes).toHaveLength(0);
  } finally {await other.close();}
});

test('a PDF pen mark survives reload, only the selected page and opted-in marks leave the reader',async({page:p})=>{
  const {readFile}=await import('node:fs/promises');
  const {getDocument}=await import('pdfjs-dist/legacy/build/pdf.mjs');
  const {createCanvas}=await import('@napi-rs/canvas');
  await begin(p);
  const source=(await fieldFiles())['assignment.pdf'];
  await pin(p,'assignment.pdf','application/pdf',source);
  await click(p,'Mark up PDF');
  await click(p,'Next PDF page');
  const canvas=p.getByLabel('Marks on PDF page 2',{exact:true});
  await expect(canvas).toBeVisible();
  await click(p,'PDF pen');
  await canvas.scrollIntoViewIfNeeded();
  const bounds=(await canvas.boundingBox())!;
  await p.mouse.move(bounds.x+bounds.width*.25,bounds.y+bounds.height*.5);
  await p.mouse.down();
  await p.mouse.move(bounds.x+bounds.width*.75,bounds.y+bounds.height*.5,{steps:10});
  await p.mouse.up();
  await expect(pane(p)).toContainText('1 mark on page 2');
  await p.reload();
  await click(p,'Mark up PDF');await click(p,'Next PDF page');
  await expect(pane(p)).toContainText('1 mark on page 2');
  const check=p.getByLabel('Include my marks in this copy');
  await expect(check).not.toBeChecked();
  for(const include of [false,true]) {
    await check.setChecked(include);
    const wait=p.waitForEvent('download');
    await click(p,'Download page 2 PDF');
    const copy=await wait;
    const bytes=await readFile(await copy.path());
    const task=getDocument({data:Uint8Array.from(bytes),verbosity:0});
    try {
      const document=await task.promise;
      expect(document.numPages).toEqual(1);
      const page=await document.getPage(1),viewport=page.getViewport({scale:1.3});
      const sheet=createCanvas(Math.ceil(viewport.width),Math.ceil(viewport.height));
      await page.render({canvas:sheet as unknown as HTMLCanvasElement,viewport}).promise;
      const pixels=sheet.getContext('2d').getImageData(sheet.width*.45,sheet.height*.495,10,12).data;
      let blue=0;
      for(let i=0;i<pixels.length;i+=4) if(pixels[i+2]-pixels[i]>45) blue++;
      if(include) expect(blue).toBeGreaterThan(6);
      else expect(blue).toBe(0);
    } finally {await task.destroy();await copy.delete();}
  }
  await click(p,'Undo last PDF mark');
  await expect(pane(p)).toContainText('0 marks on page 2');
  const project=await state(p);
  expect(project.library?.files).toHaveLength(1);
  expect(project.library?.files?.[0].revision).toBe('1');
});
