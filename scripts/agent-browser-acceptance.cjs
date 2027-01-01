const assert = require('node:assert/strict');
const { chromium } = require('../tools/web_browser/node_modules/playwright');

(async () => {
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  try {
    const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
    const base = process.env.CONTEXLA_PROOF_URL;
    const [approveId, rejectId] = process.argv.slice(2);
    assert.match(base, /^http:\/\/127\.0\.0\.1:\d+$/);
    assert.match(approveId, /^[\da-f-]{36}$/);
    assert.match(rejectId, /^[\da-f-]{36}$/);

    await page.goto(base + '/users/log-in');
    await page.locator('input[name="user[email]"]').fill(process.env.CONTEXLA_PROOF_EMAIL);
    await page.locator('input[name="user[password]"]').fill(process.env.CONTEXLA_PROOF_PASSWORD);
    await page.getByRole('button', { name: 'Log in only this time' }).click();
    await page.waitForURL((url) => url.pathname !== '/users/log-in');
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
