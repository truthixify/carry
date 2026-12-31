import {expect,test,type Page} from '@playwright/test';
import {AxeBuilder} from '@axe-core/playwright';
import {randomBytes} from 'node:crypto';

const account = () => ({handle:'pond-'+randomBytes(6).toString('hex'),password:randomBytes(18).toString('hex')});
type Person = ReturnType<typeof account>;
const button=(page:Page,name:string)=>page.getByRole('button',{name,exact:true});
const title=(page:Page)=>page.getByLabel('Note title',{exact:true});
const body=(page:Page)=>page.getByLabel('Note text');
const saved=(page:Page,revision:number)=>expect(page.getByText('Saved revision '+revision,{exact:true})).toBeVisible();

async function enter(page:Page,user:Person,signup=false) {
  await page.getByLabel('Username').fill(user.handle);
  await page.getByLabel('Passphrase',{exact:true}).fill(user.password);
  await button(page,signup?'Create account':'Sign in').click();
  if(signup) await button(page,'Open workspace').click();
  await expect(page).toHaveURL(/\/app(?:\/[a-f\d-]+)?$/);
  await expect(page.getByRole('button',{name:/Sync status/})).toBeVisible();
}
async function create(page:Page,user=account()) {
  await page.goto('/signup');
  await enter(page,user,true);
  await expect(page.getByRole('heading',{name:'A fresh page'})).toBeVisible();
  return user;
}
async function write(page:Page) {
  await page.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await title(page).fill('Pond census');
  await body(page).fill('Seven blue herons.');
}
async function logOut(page:Page) {
  await page.getByRole('button',{name:/Account & devices/}).click();
  await button(page,'Sign out').click();
  await button(page,'Sign out here').click();
  await expect(page).toHaveURL(/\/$/);
}
async function accessible(page:Page){
  const results=await new AxeBuilder({page}).withTags(['wcag2a','wcag2aa','wcag21aa']).analyze();
  expect(results.violations.map(v=>[v.id,v.nodes.map(n=>n.target)])).toEqual([]);
}

test('site links, help, privacy and private entry stay separate from the sample',async({page})=>{
  await page.goto('/');
  await expect(page.getByRole('heading',{level:1})).toHaveText(/Pick up where/);
  await expect(page.getByText('Methods thesis')).toHaveCount(0);
  await accessible(page);
  await page.getByRole('link',{name:'Help'}).first().click();
  await expect(page.getByRole('heading',{name:'Using Carry'})).toBeVisible();
  await page.getByRole('link',{name:'Privacy'}).click();
  await expect(page).toHaveURL(/\/privacy$/);
  await page.getByRole('link',{name:'Sign in'}).click();
  await page.getByLabel('Username').waitFor();
  await accessible(page);
  await page.getByRole('link',{name:'Carry home'}).click();
  await page.getByRole('link',{name:'Start writing'}).click();
  await expect(page).toHaveURL(/\/signup$/);
  await enter(page,account(),true);
  await accessible(page);
});

test('a stable link survives project and note renames, reload, history and a new login',async({page,browser})=>{
  const user=await create(page);
  await button(page,'New space').click();
  await page.getByLabel('Space name').fill('Coast');
  await button(page,'Create and write').click();
  await title(page).fill('Pond census');
  await body(page).fill('Seven blue herons.');
  await button(page,'Save to workspace').click();
  await saved(page,1);
  const link=page.url();
  await title(page).fill('Marsh birds');
  await button(page,'Save to workspace').click();
  await saved(page,2);
  await page.getByRole('main').getByRole('button',{name:'All notes'}).click();
  await button(page,'Rename Coast').click();
  await expect(page.getByLabel('Space name')).toHaveValue('Coast');
  await page.getByLabel('Space name').fill('West coast');
  await button(page,'Save name').click();
  await expect(button(page,'Rename West coast')).toBeVisible();
  await page.goBack();
  await expect(page).toHaveURL(link);
  await expect(title(page)).toHaveValue('Marsh birds');
  await page.goForward();
  await expect(button(page,'Rename West coast')).toBeVisible();
  await page.goto(link);
  await page.reload();
  await expect(body(page)).toHaveValue('Seven blue herons.');
  await expect(page.locator('.desk-crumb')).toHaveText('West coast');
  const fresh=await browser.newPage();
  await fresh.goto(link);
  await expect(fresh).toHaveURL(/\/login\?next=%2Fapp%2F/);
  await expect(fresh.locator('body')).not.toContainText('Marsh birds');
  await enter(fresh,user);
  await expect(fresh).toHaveURL(link);
  await expect(body(fresh)).toHaveValue('Seven blue herons.');
  await fresh.close();
});

test('another account and a signed-out tab cannot open the old note through history',async({page})=>{
  await create(page);
  await write(page);
  await button(page,'Save to workspace').click();
  await saved(page,1);
  const link=page.url();
  const peer=await page.context().newPage();
  await peer.goto(link);
  await expect(body(peer)).toHaveValue('Seven blue herons.');
  await logOut(page);
  await expect(peer.getByText('This account is no longer open on this device.')).toBeVisible();
  await expect(body(peer)).toHaveCount(0);
  await peer.close();
  await page.goto(link);
  await expect(page).toHaveURL(/\/login\?next=/);
  await create(page);
  await page.goto(link);
  await expect(page.getByRole('heading',{name:'Note unavailable'})).toBeVisible();
  await expect(page.locator('body')).not.toContainText('Pond census');
  await button(page,'Back to my notes').click();
  await expect(page.getByText('A fresh page')).toBeVisible();
  await page.goBack();
  await expect(page.getByRole('heading',{name:'Note unavailable'})).toBeVisible();
  await expect(body(page)).toHaveCount(0);
});

test('a first save interrupted before or after commit recovers once in a clean profile',async({page,browser})=>{
  const user=await create(page);
  await write(page);
  const link=page.url();
  let interrupted=true;
  let requests=0;
  const operations=new Set<string>();
  await page.route('**/api/carry',async route=>{
    const req=route.request().postDataJSON();
    if(req.action!=='save')return route.continue();
    requests++;
    operations.add(req.operation);
    if(interrupted) {
      if(requests>1)await route.fetch();
      return route.abort();
    }
    return route.continue();
  });
  await button(page,'Save to workspace').click();
  await expect(button(page,'Retry save')).toBeVisible();
  await page.reload();
  await expect(body(page)).toHaveValue('Seven blue herons.');
  await expect.poll(()=>requests).toBeGreaterThanOrEqual(2);
  await expect(button(page,'Retry save')).toBeVisible();
  interrupted=false;
  await button(page,'Retry save').click();
  await saved(page,1);
  expect(operations.size).toBe(1);
  const fresh=await browser.newPage();
  await fresh.goto(link);
  await enter(fresh,user);
  await saved(fresh,1);
  await button(fresh,'Revision history').click();
  await expect(fresh.locator('.history-row')).toHaveCount(1);
  await expect(fresh.getByRole('dialog')).toContainText('Seven blue herons.');
  await fresh.close();
});

test('two independent clients preserve an offline edit, review both versions and converge',async({page,browser})=>{
  const user=await create(page);
  await write(page);
  await button(page,'Save to workspace').click();
  await saved(page,1);
  const other=await browser.newPage({viewport:{width:375,height:810}});
  await other.goto(page.url());
  await enter(other,user);
  await other.context().setOffline(true);
  await body(other).fill('One egret.');
  await body(page).fill('Five herons.');
  await button(page,'Save to workspace').click();
  await saved(page,2);
  await expect(body(other)).toHaveValue('One egret.');
  await other.context().setOffline(false);
  await button(other,'Save to workspace').click();
  const dialog=other.getByRole('dialog');
  await expect(dialog).toContainText('Five herons.');
  await expect(dialog.getByLabel('Proposed text')).toHaveValue('One egret.');
  await dialog.getByLabel('Proposed text').fill('Five herons. One egret.');
  await button(other,'Save combined version').click();
  await saved(other,3);
  await page.reload();
  await expect(body(page)).toHaveValue('Five herons. One egret.');
  await other.close();
});

test('keyboard navigation, new note, search and history work at mobile, tablet and desktop widths',async({page})=>{
  await page.setViewportSize({width:375,height:812});
  await create(page);
  await write(page);
  await page.keyboard.press('Control+s');
  await saved(page,1);
  for (const width of [320,375,768,1280]) {
    await page.setViewportSize({width,height:820});
    await page.emulateMedia({colorScheme:width===768?'dark':'light',reducedMotion:'reduce'});
    expect(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth)).toBe(true);
    await expect(body(page)).toBeVisible();
    if (width<=800) await button(page,'Open navigation').click();
    await page.getByRole('searchbox').fill('herons');
    await expect(button(page,'Pond census')).toBeVisible();
    if(width<=800) {
      await page.keyboard.press('Escape');
      await expect(button(page,'Open navigation')).toBeFocused();
    }
  }
  await accessible(page);
  await page.keyboard.press('Control+k');
  await expect(page.getByRole('searchbox')).toBeFocused();
  await button(page,'Revision history').click();
  await expect(page.locator('.history-row')).toHaveCount(1);
  await accessible(page);
  await page.keyboard.press('Escape');
  await expect(button(page,'Revision history')).toBeFocused();
});

test('a delayed frame never takes input from the selected note body',async({page})=>{
  await page.clock.install({time:new Date('2026-01-01T12:00:00Z')});
  await create(page);
  await page.clock.pauseAt(new Date('2026-01-01T12:01:00Z'));
  await page.getByRole('main').getByRole('button',{name:'Write a note'}).click();
  await expect(title(page)).toBeFocused();
  await title(page).fill('Marsh');
  await body(page).focus();
  await page.clock.runFor(100);
  await expect(body(page)).toBeFocused();
  await page.keyboard.insertText('Reeds along the bank.');
  await expect(body(page)).toHaveValue('Reeds along the bank.');
  await expect(title(page)).toHaveValue('Marsh');
  await button(page,'Save to workspace').click();
  await saved(page,1);
  await page.reload();
  await expect(body(page)).toHaveValue('Reeds along the bank.');
  await expect(title(page)).toHaveValue('Marsh');
});

test('an inactive workspace stops reading and refreshes at the next interaction',async({page,browser})=>{
  await page.clock.install();
  const user=await create(page);
  await write(page);
  await expect(body(page)).toHaveValue('Seven blue herons.');
  await button(page,'Save to workspace').click();
  await saved(page,1);
  await expect(body(page)).toHaveValue('Seven blue herons.');
  const peer=await browser.newPage();
  await peer.goto(page.url());
  await enter(peer,user);
  await expect(body(peer)).toHaveValue('Seven blue herons.');
  await page.clock.fastForward('06:00');
  await expect(button(page,'Sync status, Paused')).toBeVisible();
  let reads=0;
  page.on('request',req=>{if(req.url().endsWith('/api/carry') && req.postDataJSON().action==='read') reads++;});
  await body(peer).fill('Two gulls.');
  await button(peer,'Save to workspace').click();
  await saved(peer,2);
  await page.clock.runFor(10_000);
  expect(reads).toBe(0);
  await expect(body(page)).toHaveValue('Seven blue herons.');
  await page.keyboard.press('Tab');
  await expect(body(page)).toHaveValue('Two gulls.');
  expect(reads).toBeGreaterThan(0);
  await button(page,'Sync status, Synced').click();
  await expect(page.getByText(/Last successful sync/)).toBeVisible();
  await peer.close();
});

test('a note keeps typing while the service acknowledges a previous version',async({page})=>{
  await create(page);
  await write(page);
  let release!:()=>void;
  const wait = new Promise<void>(resolve=>{release=resolve;});
  let committed = false;
  await page.route('**/api/carry',async route=>{
    if(route.request().postDataJSON().action!=='save' || committed) return route.continue();
    const response=await route.fetch();
    committed=true;
    await wait;
    await route.fulfill({response});
  });
  await page.keyboard.press('Control+s');
  await expect.poll(()=>committed).toBe(true);
  await body(page).fill('A heron and a kingfisher.');
  release();
  await expect(button(page,'Sync status, Saved here')).toBeVisible();
  await page.reload();
  await expect(body(page)).toHaveValue('A heron and a kingfisher.');
  await button(page,'Save to workspace').click();
  await saved(page,2);
  await button(page,'Revision history').click();
  await expect(page.locator('.history-row')).toHaveCount(2);
  await expect(page.locator('.history-row').last()).toContainText('Seven blue herons.');
});

test('continuing to write during a save preserves a simultaneous rename from another device',async({page,browser})=>{
  const user=await create(page);
  await write(page);
  await button(page,'Save to workspace').click();
  await saved(page,1);
  const other=await browser.newPage();
  await other.goto(page.url());
  await enter(other,user);
  await body(page).fill('A new bird by the bridge.');
  await title(other).fill('The river bank');
  await button(other,'Save to workspace').click();
  await saved(other,2);
  let release!:()=>void;
  const wait = new Promise<void>(resolve=>{release=resolve;});
  let committed=false;
  await page.route('**/api/carry',async route=>{
    if(route.request().postDataJSON().action!=='save' || committed) return route.continue();
    const response=await route.fetch();
    committed=true;
    await wait;
    await route.fulfill({response});
  });
  await page.keyboard.press('Control+s');
  await expect.poll(()=>committed).toBe(true);
  await body(page).fill('Two birds by the bridge.');
  release();
  await expect(button(page,'Sync status, Saved here')).toBeVisible();
  await expect(title(page)).toHaveValue('The river bank');
  await page.reload();
  await expect(body(page)).toHaveValue('Two birds by the bridge.');
  await button(page,'Save to workspace').click();
  await saved(page,4);
  await other.reload();
  await expect(title(other)).toHaveValue('The river bank');
  await expect(body(other)).toHaveValue('Two birds by the bridge.');
  await other.close();
});

test('local text in two open tabs survives independent reloads',async({page})=>{
  await create(page);
  await write(page);
  await button(page,'Save to workspace').click();
  await saved(page,1);
  const second=await page.context().newPage();
  await second.goto(page.url());
  await saved(second,1);
  await body(page).fill('First local paragraph.');
  await body(second).fill('An independent sentence.');
  await page.reload();
  await second.reload();
  await expect(body(page)).toHaveValue('First local paragraph.');
  await expect(body(second)).toHaveValue('An independent sentence.');
  await second.close();
});

test('a lost receipt followed by another device’s rename keeps an intentional undo',async({page,browser})=>{
  const user=await create(page);
  await write(page);
  await button(page,'Save to workspace').click();
  await saved(page,1);
  const link=page.url();
  let drop=true;
  let sent='';
  const attempts:string[]=[];
  await page.route('**/api/carry',async route=>{
    const input=route.request().postDataJSON();
    if (input.action!=='save') return route.continue();
    attempts.push(input.operation);
    if(!drop) return route.continue();
    const response=await route.fetch();
    if(response.ok()) sent=(await response.json()).receipt.operation;
    return route.abort();
  });
  await body(page).fill('Eight blue herons.');
  await button(page,'Save to workspace').click();
  await expect(button(page,'Retry save')).toBeVisible();
  await expect.poll(()=>sent).not.toBe('');
  await body(page).fill('Seven blue herons.');
  const other=await browser.newPage();
  await other.goto(link);
  await enter(other,user);
  await saved(other,2);
  await title(other).fill('Tide at noon');
  await button(other,'Save to workspace').click();
  await saved(other,3);
  await page.bringToFront();
  drop=false;
  await page.reload();
  await expect(button(page,'Sync status, Saved here')).toBeVisible();
  expect(new Set(attempts)).toEqual(new Set([sent]));
  await expect(body(page)).toHaveValue('Seven blue herons.');
  await button(page,'Save to workspace').click();
  await saved(page,4);
  await expect(title(page)).toHaveValue('Tide at noon');
  await other.reload();
  await saved(other,4);
  await expect(body(other)).toHaveValue('Seven blue herons.');
  await other.close();
});


for (const choice of ['resume','discard'] as const) {
  test('a new enrollment waits for the owner to '+choice+' a queued draft',async({page})=>{
    const user=await create(page);
    await write(page);
    await button(page,'Save to workspace').click();
    await saved(page,1);
    const link=page.url();
    const original='Seven blue herons.';
    const held=original+' Low water.';
    const later=held+' Next morning.';
    const received:{operation:string;text:string}[]=[];
    let interrupted=true;
    await page.route('**/api/carry',async route=>{
      const request=route.request().postDataJSON();
      if(request.action!=='save')return route.continue();
      received.push({operation:request.operation,text:request.text});
      return interrupted ? route.abort() : route.continue();
    });
    await body(page).fill(held);
    await button(page,'Save to workspace').click();
    await expect(button(page,'Retry save')).toBeVisible();
    await body(page).fill(later);
    await logOut(page);
    const cutoff=received.length;
    expect(cutoff).toBeGreaterThan(0);
    interrupted=false;
    await create(page);
    await page.goto(link);
    await expect(page.getByRole('heading',{name:'Note unavailable'})).toBeVisible();
    await expect(page.locator('body')).not.toContainText(held);
    await logOut(page);
    await page.goto(link);
    await enter(page,user);
    await expect(body(page)).toHaveValue(later);
    await expect(button(page,'Resume save')).toBeVisible();
    await page.reload();
    await expect(button(page,'Resume save')).toBeVisible();
    await button(page,'Discard draft').click();
    await button(page,'Keep editing').click();
    await expect(body(page)).toHaveValue(later);
    expect(received).toHaveLength(cutoff);
    if(choice==='resume'){
      await button(page,'Resume save').click();
      await expect(button(page,'Save to workspace')).toBeVisible();
      expect(received).toHaveLength(cutoff+1);
      expect(received.at(-1)).toEqual({operation:received[0].operation,text:held});
      await expect(body(page)).toHaveValue(later);
      await button(page,'Save to workspace').click();
      await saved(page,3);
      expect(received.at(-1)?.operation).not.toEqual(received[0].operation);
    } else {
      await button(page,'Discard draft').click();
      await button(page,'Discard this draft').click();
      await saved(page,1);
    }
    await page.reload();
    await saved(page,choice==='resume'?3:1);
    await expect(body(page)).toHaveValue(choice==='resume'?later:original);
    await button(page,'Revision history').click();
    await expect(page.locator('.history-row')).toHaveCount(choice==='resume'?3:1);
    expect(received).toHaveLength(cutoff+(choice==='resume'?2:0));
  });
}
