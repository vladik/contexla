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

let TurndownService;
try {
  TurndownService = require('turndown');
} catch (_) {
  // turndown is optional — markdown operation will error if missing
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
  // Pass device_scale_factor: 2 for retina/HiDPI.
  if (params.viewport) {
    opts.viewport = { width: params.viewport.width, height: params.viewport.height };
    if (params.viewport.device_scale_factor) {
      opts.deviceScaleFactor = params.viewport.device_scale_factor;
    }
  }

  if (params.dark_mode) opts.colorScheme = 'dark';

  return opts;
}

async function withPage(params, fn) {
  const context = await browser.newContext(buildContextOptions(params));
  const page = await context.newPage();
  let partial = false;
  try {
    await applyAuth(page, params.auth);

    // Navigate to URL or render raw HTML directly.
    if (params.html) {
      await page.setContent(params.html, { waitUntil: params.wait_until || 'load' });
    } else {
      try {
        await page.goto(params.url, {
          waitUntil: params.wait_until || 'load',
          timeout: params.navigation_timeout_ms || 30000
        });
      } catch (e) {
        if (e.name === 'TimeoutError') {
          partial = true;
        } else {
          throw e;
        }
      }
    }

    // Inject scripts before capture — useful for axe-core, polyfills, etc.
    if (params.addScriptTag) {
      for (const tag of Array.isArray(params.addScriptTag) ? params.addScriptTag : [params.addScriptTag]) {
        await page.addScriptTag(tag);
      }
    }

    // Wait for a specific element to appear — handles SPAs that load content after the page event.
    if (params.waitForSelector) {
      try {
        await page.waitForSelector(params.waitForSelector, { timeout: 10000 });
      } catch (_) {
        partial = true;
      }
    }

    const result = await fn(page);
    if (partial) result.partial = true;
    return result;
  } finally {
    await context.close();
  }
}

async function handleRequest({ id, operation, params }) {
  if (operation === 'ping') {
    reply(id, { pong: true });
    return;
  }

  if (!params.url && !params.html) {
    replyError(id, 'missing url or html');
    return;
  }

  try {
    let result;

    switch (operation) {
      case 'screenshot': {
        result = await withPage(params, async (page) => {
          // selector: capture a specific element instead of the full page
          const target = params.selector ? await page.$(params.selector) : null;
          if (params.selector && !target) throw new Error(`selector not found: ${params.selector}`);

          const buffer = await (target || page).screenshot({
            type: 'png',
            fullPage: !params.selector && (params.full_page || false),
            omitBackground: params.omit_background || false
          });
          return { screenshot: buffer.toString('base64'), content_type: 'image/png' };
        });
        break;
      }

      case 'pdf': {
        result = await withPage(params, async (page) => {
          const buffer = await page.pdf({
            format: params.format || 'A4',
            printBackground: params.print_background || false
          });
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

      case 'markdown': {
        if (!TurndownService) {
          replyError(id, 'turndown not installed — run: npm install in tools/web_browser');
          return;
        }
        result = await withPage(params, async (page) => {
          const bodyHtml = await page.$eval('body', el => el.innerHTML);
          const td = new TurndownService({ headingStyle: 'atx', bulletListMarker: '-', codeBlockStyle: 'fenced' });
          td.remove(['script', 'style', 'noscript']);
          const markdown = td.turndown(bodyHtml);
          return { markdown };
        });
        break;
      }

      case 'scrape': {
        if (!params.elements || !Array.isArray(params.elements) || params.elements.length === 0) {
          replyError(id, 'missing elements array — provide [{selector: "css-selector"}, ...]');
          return;
        }
        result = await withPage(params, async (page) => {
          const results = await Promise.all(
            params.elements.map(async ({ selector }) => {
              const handles = await page.$$(selector);
              const items = await Promise.all(handles.map(async (el) => {
                const [text, html, box, attrs] = await Promise.all([
                  el.textContent(),
                  el.innerHTML(),
                  el.boundingBox(),
                  el.evaluate(node =>
                    Array.from(node.attributes).map(a => ({ name: a.name, value: a.value }))
                  )
                ]);
                return {
                  text: text?.trim() || '',
                  html,
                  attributes: attrs,
                  ...(box ? { width: box.width, height: box.height, top: box.y, left: box.x } : {})
                };
              }));
              return { selector, results: items };
            })
          );
          return { elements: results };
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
        const context = await browser.newContext(buildContextOptions(params));
        const page = await context.newPage();
        try {
          await applyAuth(page, params.auth);
          const errors = [];
          page.on('console', (msg) => {
            if (msg.type() === 'error') errors.push(msg.text());
          });
          await page.goto(params.url, {
            waitUntil: params.wait_until || 'load',
            timeout: params.navigation_timeout_ms || 30000
          });
          result = { errors };
        } finally {
          await context.close();
        }
        break;
      }

      case 'network_requests': {
        const context = await browser.newContext(buildContextOptions(params));
        const page = await context.newPage();
        try {
          await applyAuth(page, params.auth);
          const requests = [];
          page.on('request', (req) => {
            requests.push({ url: req.url(), method: req.method(), resource_type: req.resourceType() });
          });
          await page.goto(params.url, {
            waitUntil: params.wait_until || 'load',
            timeout: params.navigation_timeout_ms || 30000
          });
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
