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

// Maps the numeric suffix of axe-core WCAG tags (e.g. "131" from "wcag131") to W3C Understanding page slugs.
const WCAG_SLUG = {
  '111': 'non-text-content', '121': 'audio-only-and-video-only-prerecorded',
  '122': 'captions-prerecorded', '123': 'audio-description-or-media-alternative-prerecorded',
  '124': 'captions-live', '125': 'audio-description-prerecorded',
  '131': 'info-and-relationships', '132': 'meaningful-sequence',
  '133': 'sensory-characteristics', '134': 'orientation', '135': 'identify-input-purpose',
  '136': 'identify-purpose', '141': 'use-of-color', '142': 'audio-control',
  '143': 'contrast-minimum', '144': 'resize-text', '145': 'images-of-text',
  '1410': 'reflow', '1411': 'non-text-contrast', '1412': 'text-spacing',
  '1413': 'content-on-hover-or-focus', '211': 'keyboard', '212': 'no-keyboard-trap',
  '214': 'character-key-shortcuts', '221': 'timing-adjustable', '222': 'pause-stop-hide',
  '231': 'three-flashes-or-below-threshold', '241': 'bypass-blocks', '242': 'page-titled',
  '243': 'focus-order', '244': 'link-purpose-in-context', '245': 'multiple-ways',
  '246': 'headings-and-labels', '247': 'focus-visible', '251': 'pointer-gestures',
  '252': 'pointer-cancellation', '253': 'label-in-name', '254': 'motion-actuation',
  '311': 'language-of-page', '312': 'language-of-parts', '321': 'on-focus',
  '322': 'on-input', '323': 'consistent-navigation', '324': 'consistent-identification',
  '331': 'error-identification', '332': 'labels-or-instructions', '333': 'error-suggestion',
  '334': 'error-prevention-legal-financial-data', '411': 'parsing',
  '412': 'name-role-value', '413': 'status-messages',
};

function wcagReferences(tags) {
  return (tags || [])
    .filter(t => /^wcag\d+$/.test(t))
    .map(t => {
      const code = t.slice(4);
      const slug = WCAG_SLUG[code];
      if (!slug) return null;
      const p = code[0];
      const criterion = code.length <= 3
        ? `${p}.${code[1]}.${code[2]}`
        : `${p}.${code[1]}.${code.slice(2)}`;
      return { criterion, url: `https://www.w3.org/WAI/WCAG21/Understanding/${slug}` };
    })
    .filter(Boolean);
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
  if (auth.type === 'api_key_header') {
    return page.setExtraHTTPHeaders({ [auth.credentials.header_name]: auth.credentials.token });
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

  // Explicit user agent — overrides device preset if both supplied.
  if (params.user_agent) opts.userAgent = params.user_agent;

  if (params.dark_mode) opts.colorScheme = 'dark';

  return opts;
}

async function runCapture(page, capture) {
  switch (capture.operation) {
    case 'screenshot': {
      const target = capture.selector ? await page.$(capture.selector) : null;
      if (capture.selector && !target) throw new Error(`selector not found: ${capture.selector}`);
      const buffer = await (target || page).screenshot({
        type: 'png',
        fullPage: !capture.selector && (capture.full_page || false),
        omitBackground: capture.omit_background || false
      });
      return { screenshot: buffer.toString('base64'), content_type: 'image/png' };
    }
    case 'pdf': {
      const buffer = await page.pdf({
        format: capture.format || 'A4',
        printBackground: capture.print_background || false
      });
      return { pdf: buffer.toString('base64'), content_type: 'application/pdf' };
    }
    case 'html':
      return { html: await page.content() };
    case 'markdown': {
      if (!TurndownService) throw new Error('turndown not installed — run: npm install in tools/web_browser');
      const bodyHtml = await page.$eval('body', el => el.innerHTML);
      const td = new TurndownService({ headingStyle: 'atx', bulletListMarker: '-', codeBlockStyle: 'fenced' });
      td.remove(['script', 'style', 'noscript']);
      return { markdown: td.turndown(bodyHtml) };
    }
    case 'scrape': {
      if (!capture.elements || !Array.isArray(capture.elements)) throw new Error('missing elements array');
      const results = await Promise.all(
        capture.elements.map(async ({ selector }) => {
          const handles = await page.$$(selector);
          const items = await Promise.all(handles.map(async (el) => {
            const [text, html, box, attrs] = await Promise.all([
              el.textContent(),
              el.innerHTML(),
              el.boundingBox(),
              el.evaluate(node => Array.from(node.attributes).map(a => ({ name: a.name, value: a.value })))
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
    }
    case 'inspect_links': {
      const links = await page.$$eval('a[href]', els =>
        els.map(el => ({ href: el.href, text: el.textContent.trim().slice(0, 200) }))
      );
      return { links };
    }
    case 'inspect_metadata': {
      const metadata = await page.evaluate(() => ({
        title: document.title,
        description: document.querySelector('meta[name="description"]')?.content || null,
        og_title: document.querySelector('meta[property="og:title"]')?.content || null,
        og_description: document.querySelector('meta[property="og:description"]')?.content || null,
        canonical: document.querySelector('link[rel="canonical"]')?.href || null
      }));
      return { metadata };
    }
    case 'execute_script': {
      if (!capture.script) throw new Error('missing script');
      const output = await page.evaluate(capture.script);
      return { output };
    }
    default:
      throw new Error(`unsupported snapshot operation: ${capture.operation}`);
  }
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
          await page.addScriptTag({ path: require.resolve('axe-core') });
          const axeResult = await page.evaluate(() =>
            axe.run(document, { resultTypes: ['violations', 'incomplete'] })
          );
          const mapRefs = refs => refs.length > 0
            ? { wcag: refs.map(r => r.criterion), wcag_urls: refs.map(r => r.url) }
            : { wcag: ['best-practice'] };

          const truncate = (str, len) => str && str.length > len ? str.slice(0, len) + '…' : str;
          const mapNode = n => {
            const check = [...(n.any || []), ...(n.all || []), ...(n.none || [])][0];
            return {
              selector: n.target.join(', '),
              html: truncate(n.html, 300),
              failure_summary: n.failureSummary || null,
              message: check?.message || null,
              data: check?.data || null,
              related_nodes: (n.any?.[0]?.relatedNodes || []).map(r => ({
                selector: r.target.join(', '),
                html: truncate(r.html, 150)
              }))
            };
          };

          const violations = axeResult.violations.map(v => ({
            id: v.id,
            impact: v.impact,
            description: v.description,
            help: v.help,
            help_url: v.helpUrl,
            ...mapRefs(wcagReferences(v.tags)),
            nodes_count: v.nodes.length,
            nodes: v.nodes.map(mapNode)
          }));
          const incomplete = axeResult.incomplete.map(v => ({
            id: v.id,
            impact: v.impact,
            description: v.description,
            help: v.help,
            help_url: v.helpUrl,
            ...mapRefs(wcagReferences(v.tags)),
            nodes_count: v.nodes.length,
            nodes: v.nodes.map(mapNode)
          }));
          return {
            url: page.url(),
            violations_count: violations.length,
            incomplete_count: incomplete.length,
            violations,
            incomplete
          };

        });
        break;
      }

      case 'html': {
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

      case 'snapshot': {
        if (!params.captures || !Array.isArray(params.captures) || params.captures.length === 0) {
          replyError(id, 'missing captures array');
          return;
        }
        const onPartialFailure = params.on_partial_failure || 'continue';
        result = await withPage(params, async (page) => {
          const captureResults = {};
          const captureErrors = {};
          let hasErrors = false;
          for (const capture of params.captures) {
            try {
              captureResults[capture.name] = await runCapture(page, capture);
            } catch (e) {
              if (onPartialFailure === 'fail') throw e;
              captureErrors[capture.name] = e.message;
              hasErrors = true;
            }
          }
          const out = { captures: captureResults };
          if (hasErrors) {
            out.partial = true;
            out.errors = captureErrors;
          }
          return out;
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
