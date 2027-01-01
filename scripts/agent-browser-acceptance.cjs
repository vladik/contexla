const assert = require('node:assert/strict');
const { chromium } = require('../tools/web_browser/node_modules/playwright');

async function login(page, base, email) {
  await page.goto(base + '/users/log-in');
  await page.locator('.phx-connected').waitFor({ state: 'attached' });
  await page.locator('input[name="user[email]"]').fill(email);
  await page.locator('input[name="user[password]"]').fill(process.env.CONTEXLA_PROOF_PASSWORD);
  await page.getByRole('button', { name: 'Log in only this time' }).click();
  await page.waitForURL((url) => url.pathname !== '/users/log-in', { waitUntil: 'domcontentloaded' });
}

async function verifyAgentBrowser(browser, page, base, first, second) {
  await page.goto(base + '/approvals');
  await page.waitForURL(base + '/agent?tab=approvals', { waitUntil: 'domcontentloaded' });
  await page.locator('#agent-approvals').waitFor();

  await page.goto(base + '/agent/' + first);
  await page.getByText('First stored fixture', { exact: true }).waitFor();
  await page.reload();
  await page.getByText('First stored fixture', { exact: true }).waitFor();
  const sidebar = page.locator('#app-sidebar');
  assert.equal(await sidebar.locator('a[href="/agent"]').count(), 1);
  for (const href of ['/applications', '/views', '/activities', '/operations']) {
    assert.ok(await sidebar.locator(`a[href="${href}"]`).isVisible());
  }
  await sidebar.locator('[data-sidebar-flyout-toggle="favorites"]').click();
  await page.locator('#sidebar-flyout-favorites').waitFor();
  await page.keyboard.press('Escape');
  const collapse = page.locator('[data-sidebar-collapse]');
  await collapse.click();
  await page.locator('html.sidebar-collapsed').waitFor();
  await collapse.click();
  await page.locator('html.sidebar-collapsed').waitFor({ state: 'detached' });

  const theme = page.locator('summary[aria-label="Color theme"]');
  for (const value of ['dark', 'light']) {
    await theme.click();
    await page.locator(`[data-theme-choice="${value}"]`).click();
    await page.locator(value === 'dark' ? 'html.dark' : 'html:not(.dark)').waitFor();
  }

  await page.setViewportSize({ width: 390, height: 844 });
  assert.equal(await page.evaluate(() => document.documentElement.clientWidth), 390);
  assert.equal(await page.locator('#sessions-sidebar').isVisible(), false);
  const sessions = page.getByRole('button', { name: 'Sessions', exact: true });
  await sessions.focus();
  await page.keyboard.press('Enter');
  await page.locator('#sessions-sidebar').waitFor();
  const sessionButton = page.getByRole('button', { name: 'Second acceptance session', exact: true });
  await sessionButton.focus();
  await page.keyboard.press('Enter');
  await page.waitForURL(base + '/agent/' + second, { waitUntil: 'domcontentloaded' });
  await page.getByText('Second stored fixture', { exact: true }).waitFor();
  assert.equal(await page.getByText('First stored fixture', { exact: true }).count(), 0);
  await page.getByRole('button', { name: 'Close sessions panel' }).click();
  await page.locator('#sessions-sidebar').waitFor({ state: 'hidden' });
  await page.getByRole('button', { name: 'Open navigation' }).click();
  await page.locator('#app-sidebar-backdrop').waitFor();
  await page.mouse.click(380, 100);
  await page.locator('#app-sidebar-backdrop').waitFor({ state: 'hidden' });

  const other = await browser.newPage();
  await login(other, base, process.env.CONTEXLA_PROOF_OTHER_EMAIL);
  await other.goto(base + '/agent/' + first);
  await other.waitForURL(base + '/agent', { waitUntil: 'domcontentloaded' });
  assert.equal(await other.getByText('First stored fixture', { exact: true }).count(), 0);
  await other.close();

  await page.setViewportSize({ width: 1280, height: 900 });
  const archive = page.getByRole('button', { name: 'Archive Second acceptance session' });
  await archive.focus();
  await page.keyboard.press('Enter');
  await page.getByRole('button', { name: 'Second acceptance session', exact: true })
    .waitFor({ state: 'detached' });
  await page.goto(base + '/activities');
  await page.getByText('integrity.demo_setup', { exact: true }).first().waitFor();
  console.log(`Chrome ${browser.version()} verified 1280px and 390px, keyboard sessions, both themes, shell navigation, Activity, legacy redirect, persistence, ownership and archive.`);
}

(async () => {
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  try {
    const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
    const base = process.env.CONTEXLA_PROOF_URL;
    const [approveId, rejectId] = process.argv.slice(2);
    assert.match(base, /^http:\/\/127\.0\.0\.1:\d+$/);
    await login(page, base, process.env.CONTEXLA_PROOF_EMAIL);

    if (approveId === '--integrated') {
      await verifyAgentBrowser(browser, page, base, process.argv[3], process.argv[4]);
      return;
    }

    assert.match(approveId, /^[\da-f-]{36}$/);
    assert.match(rejectId, /^[\da-f-]{36}$/);

    await page.goto(base + '/agent?tab=approvals');
    await page.locator('.phx-connected').waitFor();
    const approve = page.locator(`button[phx-click="approve_external"][phx-value-id="${approveId}"]`);
    const reject = page.locator(`button[phx-click="reject_external"][phx-value-id="${rejectId}"]`);
    await approve.click();
    await approve.waitFor({ state: 'detached' });
    await reject.click();
    await reject.waitFor({ state: 'detached' });
    await page.locator(`#approval-decision-${approveId}`).getByText('succeeded', { exact: true }).waitFor();
    await page.locator(`#approval-decision-${rejectId}`).getByText('Rejected', { exact: true }).waitFor();
    console.log('Agent Approvals tab approved and rejected real MCP requests in Chrome.');
  } finally {
    await browser.close();
  }
})().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
