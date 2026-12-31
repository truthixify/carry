import { expect,test } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import { writeFile,mkdir } from 'node:fs/promises';
import { join } from 'node:path';

const guides=['/','/features','/platforms','/get','/help','/privacy','/contact','/accessibility','/terms','/delete-account'];

for(const width of [1366,320]) test('public guide navigation at '+width+'px',async({page,request,baseURL,browserName})=>{
  test.setTimeout(100_000);
  const dir=process.env.CARRY_PUBLIC_EVIDENCE;
  if(dir) await mkdir(dir,{recursive:true});
  await page.setViewportSize({width,height:820});
  const records=[];
  for(const path of guides) {
    const response=await page.goto(path);
    expect(response?.ok(),path).toBeTruthy();
    const heading=page.getByRole('heading',{level:1});
    await expect(heading).toHaveCount(1);
    await expect(heading).toBeVisible();
    await expect(page).toHaveTitle(/Carry/);
    await expect(page.locator('link[rel=canonical]')).toHaveJSProperty('href',baseURL+path);
    await expect(page.locator('meta[property="og:image"]')).toHaveAttribute('content',baseURL+'/cover');
    await expect(page.locator('meta[name="robots"]')).toHaveAttribute('content',/noindex/);
    expect(await page.content()).not.toMatch(/Methods thesis|PRIVATE_POND|workos_client|PRIVATE_RECORDING/);
    const links=await page.locator('a').evaluateAll(rows=>rows.map(row=>row.getAttribute('href')));
    for(const url of links) {
      expect(url).toBeTruthy();
      expect([...guides,'/app','/login','/signup','/account/removal','/account/status','#main']).toContain(url!.split('?')[0]);
    }
    await expect(page.getByRole('link',{name:'Get started'})).toHaveAttribute('href','/signup');
    await expect(page.getByRole('link',{name:'Contact',exact:true}).last()).toHaveAttribute('href','/contact');
    expect(await page.evaluate(()=>document.documentElement.scrollWidth),path).toBeLessThanOrEqual(width+1);
    expect(await page.locator('a[download]').count()).toBe(0);
    // WebKit on macOS uses Option–Tab to include links in keyboard traversal.
    await page.keyboard.press(browserName==='webkit'&&process.platform==='darwin'?'Alt+Tab':'Tab');
    await expect(page.getByRole('link',{name:'Skip to content'})).toBeFocused();
    await page.keyboard.press('Enter');
    await expect(page).toHaveURL(/#main$/);
    if(width===320) {
      await page.locator('summary').first().click();
      await expect(page.getByRole('navigation',{name:'Main navigation'}).getByRole('link',{name:'Help',exact:true})).toBeVisible();
      expect(await page.evaluate(()=>document.documentElement.scrollWidth)).toBeLessThanOrEqual(width+1);
      await page.locator('summary').first().click();
    }
    if(width>900) {
      const scan=await new AxeBuilder({page}).withTags(['wcag2a','wcag2aa','wcag21a','wcag21aa']).analyze();
      expect(scan.violations.map(v=>[v.id,v.nodes.map(x=>x.target)]),path).toEqual([]);
    }
    records.push({path,status:response?.status(),audience:'public',title:await page.title(),heading:await heading.innerText(),links});
    if(dir) {
      await page.evaluate(()=>window.scrollTo(0,0));
      await page.screenshot({fullPage:true,path:join(dir,browserName+'-'+width+'-'+(path.slice(1)||'home')+'.png')});
    }
  }
  if(dir) await writeFile(join(dir,browserName+'-'+width+'.json'),JSON.stringify(records,null,2));
  await page.getByRole('link',{name:'Get started'}).click();
  await expect(page.getByRole('heading',{name:'Create your account'})).toBeVisible();
  await page.goto('/unavailable-guide');
  await expect(page.getByRole('heading',{name:'This page is unavailable.'})).toBeVisible();
  await expect(page.getByRole('link',{name:'Open workspace'})).toHaveAttribute('href','/app');
  const image=await request.get('/cover');
  expect(image.headers()['content-type']).toContain('image/png');
  const bytes=await image.body();
  expect(bytes.readUInt32BE(16)).toBe(1200);
  expect(bytes.readUInt32BE(20)).toBe(630);
  const robots=await request.get('/robots.txt');
  expect(await robots.text()).toMatch(/Disallow: \//);
});

test('request help without an account and check from a separate browser context',async({page,browser,baseURL})=>{
  await page.goto('/contact');
  await page.getByLabel('Topic').selectOption('Installation');
  await page.getByLabel('Message',{exact:true}).fill('A test build stopped installing on a tablet.');
  const received=page.waitForRequest(req=>req.url().endsWith('/api/carry'));
  await page.getByRole('button',{name:'Send request'}).click();
  const sent=(await received).postDataJSON();
  expect(Object.keys(sent).sort()).toEqual(['action','message','reference']);
  await expect(page.getByRole('heading',{name:'Request received'})).toBeVisible();
  const code=await page.getByLabel('Private reference').textContent();
  expect(page.url()).not.toContain(code);
  const next=await browser.newPage({baseURL});
  await next.goto('/contact');
  await next.getByRole('button',{name:'I have a reference'}).click();
  await next.getByLabel('Private reference').fill(code!);
  await next.getByRole('button',{name:'Check status'}).click();
  await expect(next.getByRole('heading',{name:'Request received'})).toBeVisible();
  await expect(next.getByText('A test build stopped installing on a tablet.')).toHaveCount(0);
  await next.close();
});
