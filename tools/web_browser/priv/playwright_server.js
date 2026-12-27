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

// String comparison for element_text, element_attribute assertions.
function compareValues(actual, expected, operator) {
  const a = String(actual ?? '');
  const e = String(expected ?? '');
  switch (operator) {
    case 'equals': return a === e;
    case 'contains': return a.includes(e);
    case 'starts_with': return a.startsWith(e);
    case 'ends_with': return a.endsWith(e);
    default: return a === e;
  }
}

// Numeric comparison for element_count, response_time_ms, page_load_time assertions.
function compareNumbers(actual, expected, operator) {
  const n = Number(actual);
  const e = Number(expected);
  switch (operator) {
    case 'eq': case '==': return n === e;
    case 'gte': case '>=': return n >= e;
    case 'lte': case '<=': return n <= e;
    case 'gt': case '>': return n > e;
    case 'lt': case '<': return n < e;
    default: return n === e;
  }
}

// Minimal robots.txt parser — checks User-agent: * Disallow rules only.
function parseRobotsDisallow(text, path) {
  const lines = text.split('\n').map(l => l.split('#')[0].trim());
  let inRelevantSection = false;
  for (const line of lines) {
    if (/^user-agent:/i.test(line)) {
      inRelevantSection = line.slice('user-agent:'.length).trim() === '*';
    } else if (inRelevantSection && /^disallow:/i.test(line)) {
      const disallowed = line.slice('disallow:'.length).trim();
      if (disallowed && path.startsWith(disallowed)) return true;
    }
  }
  return false;
}

// Header names that carry authentication credentials. When identity auth is active these
// must not be accepted via params.headers — doing so would bypass or supplement the
// platform-injected credentials and risk forwarding secrets to unintended destinations.
const AUTH_HEADER_NAMES = new Set([
  'authorization', 'proxy-authorization', 'x-api-key', 'x-auth-token'
]);

// Builds the auth header map for a given auth config. Returns null when no auth is configured.
function buildAuthHeaders(auth) {
  if (!auth) return null;
  if (auth.type === 'bearer' && auth.token)
    return { authorization: `Bearer ${auth.token}` };
  if (auth.type === 'basic' && auth.username && auth.password)
    return { authorization: `Basic ${Buffer.from(`${auth.username}:${auth.password}`).toString('base64')}` };
  if (auth.type === 'api_key_header' && auth.header_name)
    return { [auth.header_name]: auth.token };
  return null;
}

// Applies security controls to a browser context via context.route() (not page.route()).
// context.route() covers service worker and popup requests that page.route() misses.
//
// When authorized_origins is set:
//   - Requests to non-listed origins are aborted. URL parse failures fail closed.
//   - The page's own origin is always allowed so same-origin assets load normally.
// When auth is configured:
//   - Credentials are injected per-request via the route handler, only on allowed-origin
//     requests. setExtraHTTPHeaders is not used — that API sends auth on every request
//     including cross-origin redirects that may leave the authorized origin set.
// Returns true when the given URL's origin is in the allow-list (or when no restriction is set).
// Fails closed: returns false on URL parse errors when origins are restricted.
function originAllowed(url, hasOrigins, ownOrigin, authorizedOrigins) {
  if (!hasOrigins) return true;
  try {
    const origin = new URL(url).origin;
    return origin === ownOrigin || authorizedOrigins.some(o => {
      try { return new URL(o).origin === origin; } catch (_) { return false; }
    });
  } catch (_) {
    return false;
  }
}

// Applies security controls to a browser context via context.route() (not page.route()).
// context.route() covers service worker and popup requests that page.route() misses.
//
// When authorized_origins is set:
//   - Requests to non-listed origins are aborted. URL parse failures fail closed.
//   - The page's own origin is always allowed so same-origin assets load normally.
//   - Known limitation: origin enforcement is applied only inside the route handler.
//     Anonymous requests (no auth, origins-only) pass through route.continue() so
//     Playwright enforces the block; redirect chains for anonymous-but-restricted
//     sessions are not traversed manually. This gap only affects the rare case of
//     origins-only enforcement with server-side redirects to unauthorized destinations.
// When auth is configured:
//   - The full redirect chain is traversed inside this handler via route.fetch()
//     with maxRedirects: 0 so every hop is validated and credentials are injected.
//     Only the final non-redirect response is fulfilled back to the browser.
//   - route.continue({ headers }) and route.fulfill({ redirect_response }) are NOT
//     used: Playwright #34994 confirms the handler is not reliably invoked again for
//     redirect-following requests, so either approach would leak credentials.
//   - Known limitation: because the browser receives the redirect destination's
//     response body under the original request URL, relative-URL resolution and
//     page.url() will reflect the original URL rather than the final destination.
//     This does not affect absolute-URL assets or the HTTP response status check.
async function applySecurityControls(context, params) {
  const authHeaders = buildAuthHeaders(params.auth);
  const hasOrigins = !!(params.authorized_origins && params.authorized_origins.length > 0);

  if (!authHeaders && !hasOrigins) return;

  let ownOrigin = '';
  try { ownOrigin = new URL(params.url || '').origin; } catch (_) {}

  const origins = params.authorized_origins || [];

  await context.route('**/*', async route => {
    const reqUrl = route.request().url();

    // Non-HTTP(S) URLs (data:, blob:, etc.) cannot carry cross-origin credentials
    // and cannot be fetched via route.fetch(). Allow them through unconditionally.
    if (!reqUrl.startsWith('http://') && !reqUrl.startsWith('https://')) {
      return route.continue();
    }

    if (!originAllowed(reqUrl, hasOrigins, ownOrigin, origins)) {
      return route.abort('blockedbyclient');
    }

    if (authHeaders) {
      // Traverse the full redirect chain in this handler. route.fulfill() with a
      // 3xx response causes Playwright to follow the redirect without invoking the
      // handler again (Playwright #34994), so we must resolve every hop here and
      // fulfill only the final non-redirect response. Auth headers are injected on
      // every hop; each redirect destination is validated before following it.
      const baseHeaders = { ...route.request().headers(), ...authHeaders };
      let fetchUrl = reqUrl;
      let response;
      let remainingRedirects = 20;

      for (;;) {
        try {
          response = await route.fetch({ maxRedirects: 0, url: fetchUrl, headers: baseHeaders });
        } catch (_) {
          return route.abort('connectionfailed');
        }

        const status = response.status();
        if (status < 300 || status >= 400) break;
        if (remainingRedirects-- === 0) return route.abort('blockedbyclient');

        const location = response.headers()['location'];
        if (!location) break;

        let destUrl;
        try { destUrl = new URL(location, fetchUrl).href; } catch (_) {
          return route.abort('blockedbyclient');
        }

        if (!originAllowed(destUrl, hasOrigins, ownOrigin, origins)) {
          return route.abort('blockedbyclient');
        }

        fetchUrl = destUrl;
      }

      return route.fulfill({ response });
    }

    return route.continue();
  });
}

// Validates that params do not carry raw credentials when identity auth is configured.
// Called for every page operation. Throws on violation so the caller returns an error.
function validateInputSecurity(params) {
  if (!params.auth) return;

  if (params.headers) {
    const hasAuthHeader = Object.keys(params.headers).some(k => AUTH_HEADER_NAMES.has(k.toLowerCase()));
    if (hasAuthHeader) {
      throw new Error(
        'raw authentication headers (Authorization etc.) are not permitted when identity auth is configured; use an identity profile instead'
      );
    }
  }

  // local_storage and session_storage can carry pre-authenticated browser state.
  // SnapshotWorker blocks these upstream; this is a defence-in-depth check.
  if (params.local_storage && Object.keys(params.local_storage).length > 0) {
    throw new Error('local_storage injection is not permitted in authenticated executions');
  }
  if (params.session_storage && Object.keys(params.session_storage).length > 0) {
    throw new Error('session_storage injection is not permitted in authenticated executions');
  }
}

// Validates snapshot-specific inputs that could exfiltrate auth credentials or page state.
// execute_script captures return arbitrary JS output; custom_js assertions run arbitrary scripts;
// execute_js scenario steps run arbitrary JS that can modify page state for other captures.
// All three are disallowed when identity auth is active.
function validateSnapshotInputSecurity(params) {
  if (!params.auth) return;

  for (const capture of (params.captures || [])) {
    if (capture.operation === 'execute_script') {
      throw new Error(
        "capture operation 'execute_script' is not permitted in authenticated executions"
      );
    }
  }

  for (const assertion of (params.assertions || [])) {
    if (assertion.type === 'custom_js') {
      throw new Error(
        "assertion type 'custom_js' is not permitted in authenticated executions"
      );
    }
  }

  for (const step of ((params.scenario || {}).steps || [])) {
    if (step.type === 'execute_js') {
      throw new Error(
        "scenario step type 'execute_js' is not permitted in authenticated executions"
      );
    }
  }
}

// Build Playwright BrowserContext options from request params.
// Handles: viewport, device, user_agent, dark_mode, proxy, ca_bundle, headers.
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

  if (params.locale) opts.locale = params.locale;
  // Playwright uses timezoneId, tool input uses timezone (IANA name)
  if (params.timezone) opts.timezoneId = params.timezone;
  if (params.touch) opts.hasTouch = true;

  // Extra HTTP headers applied to every request in the context.
  if (params.headers && Object.keys(params.headers).length > 0) {
    opts.extraHTTPHeaders = params.headers;
  }

  // Proxy — Playwright context-level proxy for all requests.
  if (params.proxy) {
    opts.proxy = { server: params.proxy.url };
    if (params.proxy.username) opts.proxy.username = params.proxy.username;
    if (params.proxy.password) opts.proxy.password = params.proxy.password;
  }

  // ignore_tls_errors: explicitly opt into bypassing certificate validation.
  // ca_bundle is NOT wired to ignoreHTTPSErrors — a PEM bundle cannot be injected into
  // Chromium's trust store at runtime; callers who need TLS bypass must set this flag explicitly.
  if (params.ignore_tls_errors) opts.ignoreHTTPSErrors = true;

  // Block service workers when security controls are active. context.route() cannot
  // intercept requests that service workers handle before they reach the network,
  // so registered workers would bypass origin enforcement and auth isolation entirely.
  if (params.auth || (params.authorized_origins && params.authorized_origins.length > 0)) {
    opts.serviceWorkers = 'block';
  }

  return opts;
}

// Collect Navigation Timing + FCP from the browser's Performance API.
async function collectPerformance(page) {
  try {
    return await page.evaluate(() => {
      const nav = performance.getEntriesByType('navigation')[0];
      const paint = performance.getEntriesByType('paint').find(e => e.name === 'first-contentful-paint');
      return {
        ttfb_ms: nav && nav.responseStart > 0 ? Math.round(nav.responseStart) : null,
        dom_loaded_ms: nav && nav.domContentLoadedEventEnd > 0 ? Math.round(nav.domContentLoadedEventEnd) : null,
        page_load_ms: nav && nav.loadEventEnd > 0 ? Math.round(nav.loadEventEnd) : null,
        fcp_ms: paint ? Math.round(paint.startTime) : null
      };
    });
  } catch (_) {
    return { ttfb_ms: null, dom_loaded_ms: null, page_load_ms: null, fcp_ms: null };
  }
}

// Execute a single browser scenario step. Returns {type, passed, duration_ms, [error], [screenshot]}.
async function executeStep(page, step) {
  const timeout = step.timeout_ms || 10000;
  const start = Date.now();
  try {
    switch (step.type) {
      case 'navigate':
        await page.goto(step.url, { timeout });
        break;
      case 'wait_for':
        await page.waitForSelector(step.selector, { state: 'visible', timeout });
        break;
      case 'fill':
        await page.fill(step.selector, step.value || '', { timeout });
        break;
      case 'click':
        await page.click(step.selector, { timeout });
        break;
      case 'press': {
        const target = step.selector || 'body';
        await page.press(target, step.key || 'Enter', { timeout });
        break;
      }
      case 'assert': {
        const condition = step.condition || 'exists';
        if (condition === 'visible') {
          const visible = await page.isVisible(step.selector);
          if (!visible) throw new Error(`element not visible: ${step.selector}`);
        } else if (condition === 'hidden') {
          const visible = await page.isVisible(step.selector);
          if (visible) throw new Error(`element is visible (expected hidden): ${step.selector}`);
        } else if (condition === 'exists') {
          const el = await page.$(step.selector);
          if (!el) throw new Error(`element not found: ${step.selector}`);
        } else if (condition.startsWith('text=')) {
          const text = condition.slice(5);
          const content = await page.$eval(step.selector, el => el.textContent || '');
          if (!content.includes(text)) throw new Error(`element text does not contain "${text}"`);
        } else {
          throw new Error(`unknown assert condition: ${condition}`);
        }
        break;
      }
      case 'execute_js':
        await page.evaluate(step.script || 'undefined');
        break;
      case 'listen_network':
        // Declarative marker — network responses are already captured by page.on('response').
        // This step always passes; callers inspect assertion_results for specific URL matches.
        break;
      case 'wait_for_network':
        await page.waitForResponse(resp => resp.url().includes(step.url_pattern || ''), { timeout });
        break;
      default:
        throw new Error(`unknown step type: ${step.type}`);
    }
    return { type: step.type, passed: true, duration_ms: Date.now() - start };
  } catch (e) {
    const result = { type: step.type, passed: false, duration_ms: Date.now() - start, error: e.message };
    if (step.screenshot_on_fail) {
      try {
        const buf = await page.screenshot({ type: 'png' });
        result.screenshot = buf.toString('base64');
      } catch (_) {}
    }
    return result;
  }
}

// Evaluate a single health assertion against the loaded page.
// state: { jsErrors, failedRequests, allRequests, networkResponses, navigationStatus, performance }
async function evaluateAssertion(page, assertion, state) {
  const base = { type: assertion.type };
  if (assertion.selector !== undefined) base.selector = assertion.selector;
  if (assertion.attribute !== undefined) base.attribute = assertion.attribute;
  if (assertion.text !== undefined) base.text = assertion.text;
  if (assertion.url_pattern !== undefined) base.url_pattern = assertion.url_pattern;

  try {
    switch (assertion.type) {
      case 'selector_exists': {
        const el = await page.$(assertion.selector);
        return { ...base, passed: el !== null };
      }
      case 'selector_not_exists': {
        const el = await page.$(assertion.selector);
        return { ...base, passed: el === null };
      }
      case 'element_visible': {
        const passed = await page.isVisible(assertion.selector);
        return { ...base, passed };
      }
      case 'element_hidden': {
        const visible = await page.isVisible(assertion.selector);
        return { ...base, passed: !visible };
      }
      case 'element_enabled': {
        const passed = await page.isEnabled(assertion.selector);
        return { ...base, passed };
      }
      case 'element_attribute': {
        const actual = await page.$eval(
          assertion.selector,
          (el, attr) => el.getAttribute(attr),
          assertion.attribute
        );
        const passed = compareValues(actual, assertion.value, assertion.operator || 'equals');
        return { ...base, expected: assertion.value, actual, operator: assertion.operator || 'equals', passed };
      }
      case 'element_text': {
        const actual = await page.$eval(assertion.selector, el => el.textContent?.trim() || '');
        const passed = compareValues(actual, assertion.text, assertion.operator || 'contains');
        return { ...base, expected: assertion.text, actual, operator: assertion.operator || 'contains', passed };
      }
      case 'element_count': {
        const count = (await page.$$(assertion.selector)).length;
        const op = assertion.operator || 'gte';
        const passed = compareNumbers(count, assertion.value ?? 1, op);
        return { ...base, expected: assertion.value, actual: count, operator: op, passed };
      }
      case 'text_contains': {
        const content = await page.textContent('body');
        return { ...base, passed: Boolean(content?.includes(assertion.text)) };
      }
      case 'text_excludes': {
        const content = await page.textContent('body');
        return { ...base, passed: !content?.includes(assertion.text) };
      }
      case 'wait_for_selector': {
        try {
          await page.waitForSelector(assertion.selector, { timeout: assertion.timeout_ms || 5000 });
          return { ...base, passed: true };
        } catch (_) {
          return { ...base, passed: false, error: `selector not found within timeout: ${assertion.selector}` };
        }
      }
      case 'no_js_errors': {
        return { ...base, passed: state.jsErrors.length === 0, errors: state.jsErrors };
      }
      case 'no_error_page': {
        const bodyText = await page.textContent('body').catch(() => '');
        const title = await page.title().catch(() => '');
        const errorPatterns = [
          /\b404\b.*\bnot found\b/i, /\b500\b.*\binternal server error\b/i,
          /\b503\b.*\bservice unavailable\b/i, /\b502\b.*\bbad gateway\b/i,
          /\baccess denied\b/i, /\b403\b.*\bforbidden\b/i,
          /\ban error occurred\b/i, /\bsomething went wrong\b/i,
          /\bpage not found\b/i, /\bsite is under maintenance\b/i
        ];
        const matched = errorPatterns.find(p => p.test(title) || p.test(bodyText));
        return { ...base, passed: !matched, matched_pattern: matched ? matched.toString() : null };
      }
      case 'horizontal_overflow': {
        const hasOverflow = await page.evaluate(
          () => document.documentElement.scrollWidth > window.innerWidth
        );
        return { ...base, passed: !hasOverflow };
      }
      case 'no_mixed_content': {
        const pageUrl = page.url();
        if (!pageUrl.startsWith('https://')) return { ...base, passed: true, mixed_request_count: 0 };
        const mixed = state.allRequests.filter(r => r.url.startsWith('http://'));
        return { ...base, passed: mixed.length === 0, mixed_request_count: mixed.length };
      }
      case 'broken_images': {
        const broken = await page.evaluate(() =>
          Array.from(document.images)
            .filter(img => !img.complete || img.naturalWidth === 0)
            .map(img => img.src)
        );
        return { ...base, passed: broken.length === 0, broken_images: broken };
      }
      case 'broken_pdfs': {
        const broken = state.failedRequests
          .filter(r => /\.pdf(\?|$)/i.test(r.url))
          .map(r => r.url);
        return { ...base, passed: broken.length === 0, broken_pdfs: broken };
      }
      case 'no_failed_requests': {
        const count = state.failedRequests.length;
        return { ...base, passed: count === 0, failed_count: count };
      }
      case 'network_response': {
        const pattern = assertion.url_pattern || '';
        const match = state.networkResponses.find(r => r.url.includes(pattern));
        if (!match) {
          return { ...base, passed: false, error: `no request matched pattern: ${pattern}` };
        }
        const passed = match.status === (assertion.expected_status || 200);
        return { ...base, passed, expected_status: assertion.expected_status || 200, actual_status: match.status };
      }
      case 'http_status': {
        const expected = assertion.expected ?? 200;
        return { ...base, passed: state.navigationStatus === expected, expected, actual: state.navigationStatus };
      }
      case 'response_time_ms': {
        const actual = state.performance.ttfb_ms;
        if (actual == null) return { ...base, passed: null, error: 'TTFB unavailable' };
        return { ...base, passed: actual <= assertion.threshold, threshold: assertion.threshold, actual };
      }
      case 'page_load_time': {
        const actual = state.performance.page_load_ms;
        if (actual == null) return { ...base, passed: null, error: 'page load timing unavailable' };
        return { ...base, passed: actual <= assertion.threshold, threshold: assertion.threshold, actual };
      }
      case 'response_time_component': {
        const pattern = assertion.url_pattern || '';
        const match = state.networkResponses.find(r => r.url.includes(pattern));
        if (!match) return { ...base, passed: null, error: `no request matched pattern: ${pattern}` };
        const t = match.timing;
        const duration = t && t.responseEnd != null && t.requestStart != null
          ? Math.round(t.responseEnd - t.requestStart) : null;
        if (duration == null) return { ...base, passed: null, error: 'timing data unavailable' };
        return { ...base, passed: duration <= assertion.threshold, threshold: assertion.threshold, actual: duration };
      }
      case 'noindex_absent': {
        const noindex = await page.evaluate(() => {
          const meta = document.querySelector('meta[name="robots"]');
          return meta ? /noindex/i.test(meta.content) : false;
        });
        return { ...base, passed: !noindex };
      }
      case 'canonical_url': {
        const canonical = await page.evaluate(() =>
          document.querySelector('link[rel="canonical"]')?.href || null
        );
        if (assertion.expected) {
          return { ...base, passed: canonical === assertion.expected, expected: assertion.expected, actual: canonical };
        }
        return { ...base, passed: canonical !== null, actual: canonical };
      }
      case 'robots_txt_allows': {
        const pageUrl = new URL(page.url());
        const robotsUrl = `${pageUrl.origin}/robots.txt`;
        const checkPath = assertion.path || pageUrl.pathname;
        try {
          const robotsText = await page.evaluate(async (url) => {
            try {
              const r = await fetch(url);
              return r.ok ? await r.text() : null;
            } catch (_) { return null; }
          }, robotsUrl);
          if (robotsText == null) return { ...base, passed: true };
          return { ...base, passed: !parseRobotsDisallow(robotsText, checkPath) };
        } catch (_) {
          return { ...base, passed: null, error: 'could not fetch robots.txt' };
        }
      }
      case 'content_freshness': {
        const maxAgeMs = (assertion.max_age_hours || 24) * 3600 * 1000;
        const dateStr = await page.evaluate(() => {
          const selectors = [
            'meta[name="last-modified"]',
            'meta[property="article:modified_time"]',
            'meta[property="article:published_time"]',
            'meta[name="date"]'
          ];
          for (const sel of selectors) {
            const el = document.querySelector(sel);
            if (el && el.content) return el.content;
          }
          const time = document.querySelector('time[datetime]');
          return time ? time.getAttribute('datetime') : null;
        });
        if (!dateStr) return { ...base, passed: null, error: 'no freshness signal found on page' };
        const age = Date.now() - new Date(dateStr).getTime();
        return { ...base, passed: age <= maxAgeMs, actual: dateStr };
      }
      case 'custom_js': {
        const result = await page.evaluate(assertion.script);
        return { ...base, passed: Boolean(result) };
      }
      default:
        return { ...base, passed: null, error: `unknown assertion type: ${assertion.type}` };
    }
  } catch (e) {
    return { ...base, passed: false, error: e.message };
  }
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
  await applySecurityControls(context, params);
  const page = await context.newPage();
  let partial = false;
  try {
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

// snapshot: load a page once and run assertions + scenario + captures in one browser context.
// All inputs and outputs are declared in tool.json. No caller should bypass this operation.
async function runSnapshot(params) {
  validateSnapshotInputSecurity(params);
  const onPartialFailure = params.on_partial_failure || 'continue';

  const context = await browser.newContext(buildContextOptions(params));
  await applySecurityControls(context, params);
  const page = await context.newPage();

  // Collected during page execution — passed to assertion evaluator.
  const jsErrors = [];
  const failedRequests = [];
  const allRequests = [];
  const networkResponses = [];
  let navigationStatus = null;
  let partial = false;

  try {
    // Inject cookies into context BEFORE navigation so they're available on the first request.
    if (params.cookies && params.cookies.length > 0) {
      let targetOrigin;
      try { targetOrigin = new URL(params.url).hostname; } catch (_) { targetOrigin = ''; }
      const cookiesWithDomain = params.cookies.map(c => ({
        ...c,
        domain: c.domain || targetOrigin,
        path: c.path || '/'
      }));
      await context.addCookies(cookiesWithDomain);
    }

    // Set up event listeners BEFORE navigation — events fired during goto would be missed otherwise.
    page.on('console', msg => {
      if (msg.type() === 'error') jsErrors.push(msg.text());
    });
    page.on('request', req => {
      allRequests.push({ url: req.url(), resource_type: req.resourceType() });
    });
    page.on('requestfailed', req => {
      failedRequests.push({
        url: req.url(),
        resource_type: req.resourceType(),
        failure: req.failure()?.errorText || null
      });
    });
    // Use requestfinished (not response) so req.timing() has responseEnd populated.
    // Response fires when headers arrive; at that point responseEnd is 0.
    page.on('requestfinished', async req => {
      try {
        const resp = await req.response();
        networkResponses.push({
          url: req.url(),
          status: resp?.status() ?? null,
          timing: req.timing()
        });
      } catch (_) {}
    });

    // Navigate.
    try {
      const response = await page.goto(params.url, {
        waitUntil: params.wait_until || 'load',
        timeout: params.navigation_timeout_ms || 30000
      });
      navigationStatus = response?.status() ?? null;
    } catch (e) {
      if (e.name === 'TimeoutError') {
        partial = true;
      } else {
        throw e;
      }
    }

    // Inject localStorage and sessionStorage AFTER navigation (requires same-origin context).
    if (params.local_storage && Object.keys(params.local_storage).length > 0) {
      await page.evaluate(storage => {
        for (const [k, v] of Object.entries(storage)) localStorage.setItem(k, v);
      }, params.local_storage);
    }
    if (params.session_storage && Object.keys(params.session_storage).length > 0) {
      await page.evaluate(storage => {
        for (const [k, v] of Object.entries(storage)) sessionStorage.setItem(k, v);
      }, params.session_storage);
    }

    // Execute scenario steps in order. A step failure stops the sequence only when on_partial_failure='fail'.
    const stepResults = [];
    if (params.scenario && Array.isArray(params.scenario.steps) && params.scenario.steps.length > 0) {
      for (const step of params.scenario.steps) {
        const stepResult = await executeStep(page, step);
        stepResults.push(stepResult);
        if (!stepResult.passed && onPartialFailure === 'fail') {
          partial = true;
          break;
        }
      }
    }

    // Collect performance metrics after scenario (final page state).
    const performance = await collectPerformance(page);

    // Evaluate all assertions. A null 'passed' means unevaluable — treat as unknown, not healthy.
    const assertionResults = [];
    const state = { jsErrors, failedRequests, allRequests, networkResponses, navigationStatus, performance };
    for (const assertion of (params.assertions || [])) {
      assertionResults.push(await evaluateAssertion(page, assertion, state));
    }

    // Run optional named captures (screenshots, link inspection, etc.).
    const captureResults = {};
    const captureErrors = {};
    let hasCaptureErrors = false;
    for (const capture of (params.captures || [])) {
      try {
        captureResults[capture.name] = await runCapture(page, capture);
      } catch (e) {
        if (onPartialFailure === 'fail') throw e;
        captureErrors[capture.name] = e.message;
        hasCaptureErrors = true;
        partial = true;
      }
    }

    const out = {
      assertion_results: assertionResults,
      performance,
      failed_network_requests: failedRequests
    };
    if (stepResults.length > 0) out.step_results = stepResults;
    if (Object.keys(captureResults).length > 0) out.captures = captureResults;
    if (hasCaptureErrors) out.errors = captureErrors;
    if (partial) out.partial = true;

    return out;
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
    validateInputSecurity(params);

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
          return { markdown: td.turndown(bodyHtml) };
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
        await applySecurityControls(context, params);
        const page = await context.newPage();
        try {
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
        await applySecurityControls(context, params);
        const page = await context.newPage();
        try {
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
        if (params.auth) {
          throw new Error("operation 'execute_script' is not permitted in authenticated executions");
        }
        result = await withPage(params, async (page) => {
          const output = await page.evaluate(params.script);
          return { output };
        });
        break;
      }

      case 'snapshot': {
        if (!params.url) { replyError(id, 'snapshot requires url'); return; }
        result = await runSnapshot(params);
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
