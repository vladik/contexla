'use strict';

// This process is started by the Elixir OTP app via Port.
// It owns the Playwright browser lifecycle — BEAM never touches browser memory.
// Protocol: newline-delimited JSON over stdio.
//   Request:  { "id": <int>, "operation": <string>, "params": <object> }
//   Response: { "id": <int>, "ok": <result> }  |  { "id": <int>, "error": <string> }

let playwright;
try {
  playwright = require('playwright');
} catch (e) {
  process.stdout.write(
    JSON.stringify({ id: -2, error: `playwright not found: ${e.message}` }) + '\n',
    () => process.exit(1)
  );
  return;
}

const readline = require('readline');
const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });

let browser = null;

async function launch() {
  browser = await playwright.chromium.launch({ headless: true });
}

function reply(id, ok) {
  process.stdout.write(JSON.stringify({ id, ok }) + '\n');
}

function replyError(id, message) {
  process.stdout.write(JSON.stringify({ id, error: message }) + '\n');
}

function applyAuth(page, auth) {
  if (!auth) return Promise.resolve();
  if (auth.type === 'bearer') {
    return page.setExtraHTTPHeaders({ authorization: `Bearer ${auth.credentials.token}` });
  }
  if (auth.type === 'basic') {
    const encoded = Buffer.from(`${auth.credentials.username}:${auth.credentials.password}`).toString('base64');
    return page.setExtraHTTPHeaders({ authorization: `Basic ${encoded}` });
  }
  return Promise.resolve();
}

function buildContextOptions(params) {
  const opts = {};

  // Named device preset — overrides viewport and user agent together.
  // Examples: "iPhone 12", "iPad", "Pixel 5", "Galaxy S8"
  if (params.device) {
    const descriptor = playwright.devices[params.device];
    if (!descriptor) throw new Error(`unknown device: "${params.device}". Check playwright.devices for valid names.`);
    Object.assign(opts, descriptor);
  }

  // Explicit viewport — overrides device preset if both supplied.
  if (params.viewport) {
    opts.viewport = { width: params.viewport.width, height: params.viewport.height };
  }

  if (params.dark_mode) opts.colorScheme = 'dark';

  return opts;
}

async function withPage(params, fn) {
  const context = await browser.newContext(buildContextOptions(params));
  const page = await context.newPage();
  try {
    await applyAuth(page, params.auth);
    await page.goto(params.url, { waitUntil: params.wait_until || 'load' });
    return await fn(page);
  } finally {
    await context.close();
  }
}

async function handleRequest({ id, operation, params }) {
  if (operation === 'ping') {
    reply(id, { pong: true });
    return;
  }

  if (!params.url) {
    replyError(id, 'missing url');
    return;
  }

  try {
    let result;

    switch (operation) {
      case 'screenshot': {
        result = await withPage(params, async (page) => {
          const buffer = await page.screenshot({
            type: 'png',
            fullPage: params.full_page || false
          });
          return { screenshot: buffer.toString('base64'), content_type: 'image/png' };
        });
        break;
      }

      case 'pdf': {
        result = await withPage(params, async (page) => {
          const buffer = await page.pdf({ format: params.format || 'A4' });
          return { pdf: buffer.toString('base64'), content_type: 'application/pdf' };
        });
        break;
      }

      case 'accessibility': {
        result = await withPage(params, async (page) => {
          const snapshot = await page.accessibility.snapshot();
          return { accessibility: snapshot };
        });
        break;
      }

      case 'html':
      case 'dom_snapshot': {
        result = await withPage(params, async (page) => {
          return { html: await page.content() };
        });
        break;
      }

      case 'inspect_links': {
        result = await withPage(params, async (page) => {
          const links = await page.$$eval('a[href]', (els) =>
            els.map((el) => ({ href: el.href, text: el.textContent.trim().slice(0, 200) }))
          );
          return { links };
        });
        break;
      }

      case 'inspect_metadata': {
        result = await withPage(params, async (page) => {
          const metadata = await page.evaluate(() => ({
            title: document.title,
            description: document.querySelector('meta[name="description"]')?.content || null,
            og_title: document.querySelector('meta[property="og:title"]')?.content || null,
            og_description: document.querySelector('meta[property="og:description"]')?.content || null,
            canonical: document.querySelector('link[rel="canonical"]')?.href || null
          }));
          return { metadata };
        });
        break;
      }

      case 'console_errors': {
        const context = await browser.newContext();
        const page = await context.newPage();
        try {
          await applyAuth(page, params.auth);
          const errors = [];
          page.on('console', (msg) => {
            if (msg.type() === 'error') errors.push(msg.text());
          });
          await page.goto(params.url, { waitUntil: params.wait_until || 'load' });
          result = { errors };
        } finally {
          await context.close();
        }
        break;
      }

      case 'network_requests': {
        const context = await browser.newContext();
        const page = await context.newPage();
        try {
          await applyAuth(page, params.auth);
          const requests = [];
          page.on('request', (req) => {
            requests.push({ url: req.url(), method: req.method(), resource_type: req.resourceType() });
          });
          await page.goto(params.url, { waitUntil: params.wait_until || 'load' });
          result = { requests };
        } finally {
          await context.close();
        }
        break;
      }

      case 'execute_script': {
        if (!params.script) { replyError(id, 'missing script'); return; }
        result = await withPage(params, async (page) => {
          const output = await page.evaluate(params.script);
          return { output };
        });
        break;
      }

      default:
        replyError(id, `unknown operation: ${operation}`);
        return;
    }

    reply(id, result);
  } catch (e) {
    replyError(id, e.message);
  }
}

async function main() {
  let browserReady = false;
  const queued = [];

  // Register stdin handler BEFORE awaiting launch so pings sent during startup are not lost.
  rl.on('line', (line) => {
    let req;
    try { req = JSON.parse(line); } catch (_) { return; }

    // Ping never needs the browser — reply immediately so health checks don't time out.
    if (req.operation === 'ping') {
      reply(req.id, { pong: true });
      return;
    }

    if (browserReady) {
      handleRequest(req);
    } else {
      queued.push(req);
    }
  });

  rl.on('close', () => process.exit(0));

  try {
    await launch();
  } catch (e) {
    // id -2: launch error captured by PlaywrightServer before process exits.
    // Use the write callback to guarantee the line flushes before exit (Windows pipe buffering).
    process.stdout.write(
      JSON.stringify({ id: -2, error: `browser launch failed: ${e.message.split('\n')[0]}` }) + '\n',
      () => process.exit(1)
    );
    return;
  }

  browserReady = true;
  // id -1: ready signal
  reply(-1, { ready: true });

  // Drain any requests that arrived while the browser was launching.
  for (const req of queued) handleRequest(req);
  queued.length = 0;
}

main();
