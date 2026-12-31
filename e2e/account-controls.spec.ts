import { test,expect,type Page } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';
import { randomUUID } from 'node:crypto';

const person=()=>({handle:'ivy-'+randomUUID().slice(0,10),password:randomUUID()});
async function authenticate(page:Page,account:ReturnType<typeof person>,create=false) {
  await page.getByLabel('Username').fill(account.handle);
  await page.getByLabel('Passphrase',{exact:true}).fill(account.password);
  await page.getByRole('button',{name:create?'Create account':'Sign in',exact:true}).click();
  if(create) await page.getByRole('button',{name:'Open workspace'}).click();
}
async function accessible(page:Page) {
  const results=await new AxeBuilder({page}).withTags(['wcag2a','wcag2aa','wcag21a','wcag21aa']).analyze();
  expect(results.violations.map(v=>[v.id,v.nodes.map(n=>n.target)])).toEqual([]);
}

test('manage a profile, download personal data, reauthenticate and remove after cancellation',async({page,browser,baseURL})=>{
  const user=person();
  await page.goto('/signup');
  await authenticate(page,user,true);
  await page.getByRole('button',{name:/Account & devices/}).click();
  await page.getByRole('link',{name:'Account settings'}).click();
  await page.getByLabel('Display name').fill('Marsh visitor');
  await page.getByLabel('Time zone').selectOption('Africa/Lagos');
  await page.getByLabel('Language').selectOption('fr');
  await page.getByRole('button',{name:'Save profile'}).click();
  await expect(page.getByText('Profile saved to your account.')).toBeVisible();
  await page.reload();
  await expect(page.getByLabel('Time zone')).toHaveValue('Africa/Lagos');
  await expect(page.getByLabel('Language')).toHaveValue('fr');
  await accessible(page);
  const downloading=page.waitForEvent('download');
  await page.getByRole('button',{name:'Download account data'}).click();
  const copy=await downloading;
  const stream=await copy.createReadStream();
  let body='';
  for await(const chunk of stream) body+=chunk;
  expect(JSON.parse(body).profile.displayName).toBe('Marsh visitor');
  expect(body).not.toMatch(/token|passphrase|recovery|provider_session|secret/);
  await page.getByRole('link',{name:'Review account deletion'}).click();
  await page.getByRole('button',{name:'Cancel removal'}).click();
  await expect(page.getByLabel('Display name')).toHaveValue('Marsh visitor');
  await page.goto('/delete-account');
  await page.getByRole('link',{name:'Start a deletion request'}).click();
  await expect(page.getByRole('button',{name:'Delete my account'})).toHaveCount(0);
  await page.getByRole('button',{name:'Verify my identity'}).click();
  await authenticate(page,user);
  const final=page.getByRole('button',{name:'Delete my account'});
  await expect(final).toBeDisabled();
  await expect(page.getByRole('heading',{name:'Last check'})).toBeVisible();
  await accessible(page);
  const ref=await page.getByLabel('Removal reference').textContent();
  await page.getByRole('checkbox').check();
  await expect(final).toBeDisabled();
  await page.getByLabel('Type DELETE to confirm').fill('DELETE');
  await final.click();
  await expect(page.getByRole('heading',{name:'Workspace removed'})).toBeVisible();
  const second=await browser.newPage({baseURL});
  await second.goto('/account/status');
  await second.getByLabel('Removal reference').fill(ref!);
  await second.getByRole('button',{name:'Check status'}).click();
  await expect(second.getByRole('heading',{name:'Workspace removed'})).toBeVisible();
  await expect(second.getByText('Marsh visitor')).toHaveCount(0);
  await second.close();
  await page.goto('/app');
  await expect(page).toHaveURL(/\/login/);
  await page.goto('/signup');
  await authenticate(page,user,true);
  await expect(page.getByRole('heading',{name:'A fresh page'})).toBeVisible();
});

test('a signed-out removal link returns to the right page and a new identity clears pending confirmation',async({page})=>{
  const first=person(),second=person();
  await page.setViewportSize({width:360,height:740});
  await page.goto('/delete-account');
  await page.getByRole('link',{name:'Start a deletion request'}).click();
  await expect(page).toHaveURL(/\/login\?next=%2Faccount%2Fremoval/);
  await page.getByRole('link',{name:'Create account'}).click();
  await authenticate(page,first,true);
  await page.getByRole('button',{name:'Verify my identity'}).click();
  await page.getByRole('link',{name:'Create account'}).click();
  await authenticate(page,second,true);
  await expect(page.getByRole('heading',{name:second.handle})).toBeVisible();
  await expect(page.getByRole('button',{name:'Delete my account'})).toHaveCount(0);
  await expect(page.getByText(/The account changed/)).toBeVisible();
  expect(await page.evaluate(()=>document.documentElement.scrollWidth)).toBeLessThanOrEqual(361);
  await page.goBack();
  await expect(page.getByText(first.handle)).toHaveCount(0);
});
