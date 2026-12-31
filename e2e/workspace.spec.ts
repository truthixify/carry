import { expect, test, type Browser, type Page } from '@playwright/test';
import { AxeBuilder } from '@axe-core/playwright';

const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true });
const edit = (page: Page) => button(page, 'Edit passage');
const connect = (page: Page) => button(page, 'Connect device');
const field = (page: Page) => page.getByRole('textbox', { name: /Edit paragraph|Your version/ });
const section = (page: Page, id: string) => page.locator('[id="section-' + id + '"]');
async function start(page: Page) {
  await page.goto('/preview');
  await expect(page.getByRole('heading', { name: 'Research methods' })).toBeVisible();
}
async function phoneFor(page: Page, browser: Browser) {
  const context = await browser.newContext({
    viewport: { width: 390, height: 844 },
    isMobile: true,
    hasTouch: true,
  });
  const phone = await context.newPage();
  await phone.goto(page.url());
  await expect(edit(phone)).toBeVisible();
  await connect(page).click();
  await button(page, 'Create pairing code').click();
  const code = await page.getByLabel('One-time code').innerText();
  await connect(phone).click();
  await button(phone, 'Enter a code').click();
  await phone.getByLabel('Pairing code', { exact: true }).fill(code);
  await button(phone, 'Connect this device').click();
  await expect(phone.getByRole('dialog')).toHaveCount(0);
  await expect(page.getByText('Device connected.')).toBeVisible();
  await button(page, 'Close').click();
  return phone;
}

test('the browser and mobile viewport share a selected source, location, question and accepted edit', async ({
  page,
  browser,
}) => {
  await start(page);
  await button(page, 'Open source').click();
  const dialog = page.getByRole('dialog');
  await expect(dialog.getByRole('heading')).toHaveText('Assignment brief');
  await expect(dialog.locator('mark')).toHaveText(
    'Explain why incomplete responses were excluded from your analysis.',
  );
  await page.keyboard.press('Escape');
  await expect(button(page, 'Open source')).toBeFocused();
  await button(page, 'Survey responses').click();
  await expect(dialog.locator('tr[data-anchor=true]')).toHaveText('Usable responses40');
  await page.keyboard.press('Escape');
  await button(page, '3.3 Data analysis').click();
  await expect(section(page, '3.3')).toHaveClass(/current/);
  const phone = await phoneFor(page, browser);
  await expect(section(phone, '3.3')).toBeVisible();
  await expect(phone.getByText('Usable responses · 40').filter({ visible: true })).toBeVisible();
  await expect(phone.getByText(/Why did you exclude/).filter({ visible: true })).toBeVisible();
  await button(phone, 'Previous section').click();
  await expect(section(phone, '3.2')).toBeVisible();
  await edit(phone).click();
  const words =
    'We excluded incomplete responses because the working hours field was necessary for comparison.';
  await field(phone).fill(words);
  await expect(button(phone, 'Saved here')).toBeVisible();
  await expect(page.getByText(words)).toHaveCount(0);
  await button(phone, 'Save to workspace').click();
  await expect(button(phone, 'Synced')).toBeVisible();
  await expect(section(page, '3.2')).toContainText(words);
  await expect(section(page, '3.3')).not.toContainText(words);
  await button(page, 'Activity').click();
  await expect(dialog.getByText('Edited Sampling and selection')).toBeVisible();
  await expect(dialog.getByText(/^Phone ·/)).toBeVisible();
  await expect(dialog.getByText('At save · Survey responses · Sample · Rev A, line 4')).toBeVisible();
  await page.keyboard.press('Escape');
  await button(page, 'Mark resolved').click();
  await expect(button(phone, 'Reopen question')).toBeVisible();
  await phone.context().close();
});

test('quick navigation keeps the last section and source when acknowledgement is slow', async ({ page }) => {
  const first = Promise.withResolvers<void>();
  const release = Promise.withResolvers<void>();
  const sent: string[] = [];
  await page.route('**/api/workspace', async (route) => {
    const input = route.request().postDataJSON();
    if (input.action !== 'focus') return route.continue();
    sent.push(input.section + '/' + input.source);
    if (sent.length !== 1) return route.continue();
    const response = await route.fetch();
    first.resolve();
    await release.promise;
    await route.fulfill({ response });
  });
  await start(page);
  await button(page, 'Survey responses').click();
  await first.promise;
  try {
    await page.keyboard.press('Escape');
    await button(page, '3.1 Study design').click();
    await button(page, '3.3 Data analysis').click();
    await expect(section(page, '3.3')).toHaveClass(/current/);
    await expect(button(page, 'Syncing…')).toBeVisible();
    await expect(page.getByText('Usable responses · 40').filter({ visible: true })).toBeVisible();
  } finally {
    release.resolve();
  }
  await expect(button(page, 'Synced')).toBeVisible();
  expect(sent).toEqual(['3.2/table', '3.3/table']);
  await page.reload();
  await expect(section(page, '3.3')).toHaveClass(/current/);
  await expect(page.getByText('Usable responses · 40').filter({ visible: true })).toBeVisible();
});

test('an idle tab pauses requests, then catches up with the phone on interaction', async ({ page, browser }) => {
  await page.clock.install();
  await start(page);
  const phone = await phoneFor(page, browser);
  await page.clock.fastForward('06:00');
  await expect(button(page, 'Paused')).toBeVisible();
  let reads = 0;
  page.on('request', (request) => {
    if (request.url().endsWith('/api/workspace') && request.postDataJSON().action === 'read') reads++;
  });
  await edit(phone).click();
  const text = 'The questionnaire needed a complete response for the comparison.';
  await field(phone).fill(text);
  await button(phone, 'Save to workspace').click();
  await expect(button(phone, 'Synced')).toBeVisible();
  await page.clock.runFor(10_000);
  expect(reads).toBe(0);
  await expect(section(page, '3.2')).not.toContainText(text);
  await page.keyboard.press('Tab');
  await expect(section(page, '3.2')).toContainText(text);
  await expect(button(page, 'Synced')).toBeVisible();
  expect(reads).toBeGreaterThan(0);
  await phone.context().close();
});

test('disconnected phone keeps a draft, reviews a competing edit and sends only a deliberate resolution', async ({
  page,
  browser,
}) => {
  await start(page);
  const phone = await phoneFor(page, browser);
  await edit(phone).click();
  const local = 'Phone explanation for missing survey answers.';
  const remote = 'Laptop wording about the exclusion criteria.';
  await field(phone).fill(local);
  await phone.context().setOffline(true);
  await button(phone, 'Save to workspace').click();
  await expect(phone.getByText(/Waiting to sync/)).toBeVisible();
  await edit(page).click();
  await field(page).fill(remote);
  await button(page, 'Save to workspace').click();
  await expect(section(page, '3.2')).toContainText(remote);
  await expect(page.getByText(local)).toHaveCount(0);
  await phone.context().setOffline(false);
  await expect(phone.getByText('Two versions of this passage')).toBeVisible();
  await expect(phone.getByText(remote)).toBeVisible();
  await expect(field(phone)).toHaveValue(local);
  await phone.reload();
  await expect(field(phone)).toHaveValue(local);
  await expect(phone.getByText(remote)).toBeVisible();
  await button(phone, 'Keep editing my version').click();
  await expect(field(phone)).toHaveValue(local);
  await page.reload();
  await expect(section(page, '3.2')).toContainText(remote);
  await expect(section(page, '3.2')).not.toContainText(local);
  await field(phone).fill(remote + ' ' + local);
  await button(phone, 'Save to workspace').click();
  await expect(section(page, '3.2')).toContainText(remote + ' ' + local);
  await phone.context().close();
});

test('the service may accept a save but lose the response, retrying keeps one revision', async ({
  page,
  browser,
}) => {
  await start(page);
  const phone = await phoneFor(page, browser);
  await edit(phone).click();
  await field(phone).fill('One contribution from the phone.');
  let attempts = 0;
  await phone.route('**/api/workspace', async (route) => {
    if (route.request().postDataJSON().action === 'edit' && ++attempts === 1) {
      await route.fetch();
      await route.abort('failed');
    } else await route.continue();
  });
  await button(phone, 'Save to workspace').click();
  await expect(section(page, '3.2')).toContainText('One contribution from the phone.');
  await expect(button(phone, 'Synced')).toBeVisible({ timeout: 14000 });
  expect(attempts).toBe(2);
  await expect(page.locator('.doc-info')).toContainText('Revision 2');
  await button(page, 'Activity').click();
  await expect(page.getByText('Edited Sampling and selection')).toHaveCount(1);
  await phone.context().close();
});

test('a local edit survives reload and switching spaces, without entering another project or browser', async ({
  page,
  browser,
}) => {
  await start(page);
  const personal = 'Only the Methods space on this browser should show this.';
  await edit(page).click();
  await field(page).fill(personal);
  await page.reload();
  await expect(field(page)).toHaveValue(personal);
  await button(page, 'Field notes').click();
  await expect(page.getByRole('heading', { name: 'Shoreline survey' })).toBeVisible();
  await expect(page.locator('body')).not.toContainText('incomplete responses');
  await expect(page.locator('textarea')).toHaveCount(0);
  await button(page, 'Search').click();
  await page.getByRole('searchbox').fill('incomplete');
  await expect(page.getByText('Nothing found', { exact: false })).toBeVisible();
  await page.keyboard.press('Escape');
  await button(page, 'Methods thesis').click();
  await expect(field(page)).toHaveValue(personal);
  await button(page, 'Save to workspace').click();
  await expect(section(page, '3.2')).toContainText(personal);
  const other = await browser.newPage();
  await other.goto(page.url());
  await expect(other.getByRole('heading', { name: 'Research methods' })).toBeVisible();
  await expect(section(other, '3.2')).not.toContainText(personal);
  await other.close();
});

test('missing example source gives an actionable error, retry restores the passage', async ({ page }) => {
  await page.route('**/api/workspace', async (route) => {
    const request = route.request().postDataJSON();
    if (request.action !== 'start') return route.continue();
    const response = await route.fetch();
    const json = await response.json();
    const brief = json.data.space.sources.brief;
    Object.assign(brief, {
      rows: [],
      anchor: -1,
      problem: 'Source unavailable. Restore assignment-brief.txt and retry.',
    });
    json.data.suggestion = null;
    await route.fulfill({ response, json });
  });
  await start(page);
  await expect(page.getByRole('complementary', { name: 'Passage context' }).getByRole('alert')).toContainText(
    'Restore assignment-brief.txt',
  );
  await button(page, 'Retry source').click();
  await button(page, 'Open source').click();
  await expect(page.getByRole('dialog').locator('mark')).toContainText('incomplete responses');
});

test('keyboard and accessible layouts across narrow, tablet and desktop widths', async ({ page }) => {
  await start(page);
  for (const [width, height] of [
    [320, 640],
    [375, 812],
    [768, 1024],
    [1280, 800],
  ]) {
    await page.setViewportSize({ width, height });
    await page.emulateMedia({ colorScheme: width === 768 ? 'dark' : 'light', reducedMotion: 'reduce' });
    const result = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze();
    expect(result.violations.map((item) => item.id)).toEqual([]);
    expect(
      await page.evaluate(
        () =>
          document.documentElement.scrollWidth <= innerWidth &&
          [...document.querySelectorAll('main,aside,header')].every((el) => el.scrollWidth <= el.clientWidth),
      ),
    ).toBeTruthy();
  }
  await page.keyboard.press('Control+k');
  await expect(page.getByRole('searchbox')).toBeFocused();
  await page.getByRole('searchbox').fill('grouped');
  await page.keyboard.press('Enter');
  await expect(section(page, '3.3')).toHaveClass(/current/);
  await connect(page).focus();
  await page.keyboard.press('Enter');
  await expect(page.getByRole('dialog')).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(connect(page)).toBeFocused();
});

test('two tabs can recover independent unsent copies from the same paragraph', async ({ page }) => {
  await start(page);
  await edit(page).click();
  await field(page).fill('Common wording.');
  const next = await page.context().newPage();
  await next.goto(page.url());
  await expect(field(next)).toHaveValue('Common wording.');
  await field(page).fill('First unsent copy.');
  await field(next).fill('Second unsent copy.');
  await next.close();
  await page.reload();
  await expect(field(page)).toHaveValue(/^(First|Second) unsent copy\.$/);
  const first = await field(page).inputValue();
  await button(page, 'Saved here').click();
  await button(page, 'Open other local edit').click();
  await expect(field(page)).toHaveValue(
    first === 'First unsent copy.' ? 'Second unsent copy.' : 'First unsent copy.',
  );
});

test('an active paired device loses access after the owner disconnects it', async ({ page, browser }) => {
  await start(page);
  const phone = await phoneFor(page, browser);
  await connect(page).click();
  await button(page, 'Disconnect Phone').click();
  await button(page, 'Disconnect').click();
  await expect(button(phone, 'Start a new sample')).toBeVisible();
  await expect(phone.getByText(/Why did you exclude/)).toHaveCount(0);
  await phone.context().close();
});

test('enlarged text and keyboard scrolling keep the highlighted source reachable', async ({ page }) => {
  await page.setViewportSize({ width: 320, height: 680 });
  await start(page);
  await page.evaluate(() => {
    document.documentElement.style.fontSize = '150%';
  });
  await button(page, 'Open source').click();
  const content = page.getByRole('region', { name: 'Assignment brief contents' });
  await content.focus();
  await expect(content).toBeFocused();
  await expect(content.locator('mark')).toBeInViewport();
  const scan = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21aa']).analyze();
  expect(scan.violations.map((v) => v.id)).toEqual([]);
  await page.keyboard.press('Escape');
  await expect(button(page, 'Open source')).toBeFocused();
});
