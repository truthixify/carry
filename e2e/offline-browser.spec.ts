import {test,expect,type Page} from '@playwright/test';
import {begin,click,dialogue,panel,enter} from '../tests/sharing-journey';
import {state} from '../tests/evidence-journey';
import {fieldFiles} from '../tests/source-files';
import {randomUUID} from 'node:crypto';

const phrase=()=>randomUUID();
async function setup(p:Page,pass:string,readings=true) {
  await begin(p);
  if(readings) {
    const files=await fieldFiles();
    await p.locator('#desk-writing').drop({files:{name:'results.csv',mimeType:'text/csv',buffer:files['results.csv']}});
    await dialogue(p,'Save original').click();await dialogue(p,'Read beside note').click();
    await expect(p.getByRole('complementary',{name:'Reference pane'})).toContainText('Shallow');
  }
  await click(p,'Offline project');
  if(readings) await panel(p).getByRole('checkbox',{name:/results.csv/}).check();
  await p.getByLabel('Offline phrase',{exact:true}).fill(pass);
  await p.getByLabel('Confirm offline phrase').fill(pass);
  await p.getByLabel('This is my personal device').check();
}
async function prepare(p:Page) {
  await dialogue(p,'Prepare offline').click({timeout:5000});
  await expect(panel(p)).toContainText('Ready offline',{timeout:16000});
  await dialogue(p,'Close').click();
}
async function unlock(p:Page,pass:string) {
  await p.getByLabel('Offline phrase',{exact:true}).fill(pass);
  await click(p,'Unlock project');
}
async function evict(p:Page) {
  await p.evaluate(()=>new Promise<void>((ok,fail)=>{
    const open=indexedDB.open('carry-prepared-v1');
    open.onsuccess=()=>{
      const db=open.result;
      const tx=db.transaction('files','readwrite');
      tx.oncomplete=()=>{db.close();ok();};tx.onabort=()=>fail();
      const files=tx.objectStore('files');
      const cursor=files.openCursor();
      cursor.onsuccess=()=>{if(!cursor.result) fail();else cursor.result.delete();};
    };
    open.onerror=()=>fail();
  }));
}
test('close every tab, unlock a verified original with no network, edit, reconnect once',async({page:p,context})=>{
  const key=phrase();
  await setup(p,key);
  const target=p.url();
  await prepare(p);
  await p.close();
  await context.setOffline(true);
  const q=await context.newPage();
  try {
    await q.goto(target);
    await expect(q.getByText('Open a local copy')).toBeVisible();
    await expect(q.locator('body')).not.toContainText('Riverside notes');
    await unlock(q,phrase());
    await expect(q.getByRole('alert').filter({hasText:'Couldn’t unlock'})).toBeVisible();
    await unlock(q,key);
    await expect(q.getByLabel('Note text',{exact:true})).toHaveValue('The first reading was clear.');
    await click(q,'Open reference pane');
    await q.getByLabel('Project source').selectOption({label:'results.csv'});
    await expect(q.getByRole('complementary',{name:'Reference pane'})).toContainText('Shallow');
    await q.getByLabel('Note text',{exact:true}).fill('Offline reading · 12');
    await click(q,'Save to workspace');
    await expect(q.getByRole('button',{name:'Sync status, Waiting to sync'})).toBeVisible();
    await context.setOffline(false);
    await expect(q.getByText('Saved revision 2',{exact:true})).toBeVisible({timeout:15000});
    const snapshot=await state(q);
    expect(snapshot.notes).toHaveLength(1);
    expect(snapshot.notes[0].blocks[0].text).toBe('Offline reading · 12');
    expect(snapshot.notes[0].revision).toBe(2);
  } finally {await context.setOffline(false);await q.close();}
});

test('a missing original withdraws readiness without erasing a pending edit and repair restores it',async({page:p})=>{
  const key=phrase();await setup(p,key);await prepare(p);
  await p.getByLabel('Note text',{exact:true}).fill('Unsent private paragraph');
  await evict(p);
  await click(p,'Offline project');
  await p.getByLabel('Offline phrase',{exact:true}).fill(key);
  await click(p,'Check saved copy');
  await expect(panel(p)).toContainText('Missing or unreadable files · results.csv');
  await expect(panel(p)).not.toContainText('Ready offline');
  await p.getByLabel('Confirm offline phrase').fill(key);
  await p.getByLabel('This is my personal device').check();
  await panel(p).getByRole('checkbox',{name:/results.csv/}).check();
  await prepare(p);
  await click(p,'Offline project');await click(p,'Remove copy');await click(p,'Remove only offline project');
  await expect(panel(p)).toContainText('Offline project removed.');
  await dialogue(p,'Close').click();
  await expect(p.getByLabel('Note text',{exact:true})).toHaveValue('Unsent private paragraph');
  const a=await state(p);
  expect(a.notes[0].revision).toBe(1);expect(a.library?.files).toHaveLength(1);
});

test('reject low storage, keep drafts local and leave no offline unlock for another account',async({page:p,context})=>{
  const key=phrase();
  await p.addInitScript(()=>{if(sessionStorage.getItem('qa:pressure')==='low')
    Object.defineProperty(navigator.storage,'estimate',{value:async()=>({usage:4999,quota:5000})});});
  await setup(p,key,false);
  await p.evaluate(()=>sessionStorage.setItem('qa:pressure','low'));await p.reload();
  await click(p,'Offline project');
  await expect(panel(p)).toContainText('Not enough browser storage');
  await expect(dialogue(p,'Prepare offline')).toBeDisabled();
  await p.evaluate(()=>sessionStorage.removeItem('qa:pressure'));await p.reload();
  await click(p,'Offline project');await p.getByLabel('Offline phrase',{exact:true}).fill(key);
  await p.getByLabel('Confirm offline phrase').fill(key);await p.getByLabel('This is my personal device').check();
  await prepare(p);
  await context.clearCookies();await enter(p);
  await context.setOffline(true);
  try {
    await p.reload();
    await expect(p.locator('body')).toContainText('No active copy is available');
    await expect(p.locator('body')).not.toContainText('Riverside notes');
    await expect(p.getByLabel('Offline phrase',{exact:true})).toHaveCount(0);
  } finally {await context.setOffline(false);}
});
