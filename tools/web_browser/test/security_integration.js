'use strict';

// Browser security integration test.
// Run from the tools/web_browser directory: node test/security_integration.js
//
// Spins up two local HTTP servers (authorized + unauthorized), launches
// playwright_server.js via its stdio protocol, and verifies that:
//   1. Auth credentials reach the authorized server.
//   2. The unauthorized server receives no requests when authorized_origins is set.
//   3. A cross-origin redirect from authorized → unauthorized is blocked.
//   4. An unauthenticated snapshot with no origin restriction loads normally.

const { createServer } = require('http');
const { spawn } = require('child_process');
const { join } = require('path');
const assert = require('assert');
const readline = require('readline');

const AUTHORIZED_PORT = 18701;
const UNAUTHORIZED_PORT = 18702;
const AUTHORIZED_ORIGIN = `http://127.0.0.1:${AUTHORIZED_PORT}`;
const UNAUTHORIZED_ORIGIN = `http://127.0.0.1:${UNAUTHORIZED_PORT}`;

// --- Test infrastructure --------------------------------------------------

function startServer(port, handler) {
  return new Promise((resolve, reject) => {
    const server = createServer(handler);
    server.listen(port, '127.0.0.1', () => resolve(server));
    server.on('error', reject);
  });
}

function startPlaywright() {
  const serverPath = join(__dirname, '..', 'priv', 'playwright_server.js');
  const proc = spawn(process.execPath, [serverPath], { stdio: ['pipe', 'pipe', 'inherit'] });
  const rl = readline.createInterface({ input: proc.stdout, crlfDelay: Infinity });

  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('playwright startup timeout')), 30000);
    rl.on('line', line => {
      let msg;
      try { msg = JSON.parse(line); } catch (_) { return; }
      if (msg.id === -1 && msg.ok && msg.ok.ready) {
        clearTimeout(timer);
        resolve({ proc, rl });
      }
    });
    proc.on('error', reject);
  });
}

function sendRequest(proc, rl, payload, timeoutMs = 30000) {
  return new Promise((resolve, reject) => {
    const id = Date.now() * 1000 + Math.floor(Math.random() * 1000);
    const timer = setTimeout(() => {
      rl.off('line', handler);
      reject(new Error(`request ${id} timed out after ${timeoutMs}ms`));
    }, timeoutMs);
    const handler = line => {
      let msg;
      try { msg = JSON.parse(line); } catch (_) { return; }
      if (msg.id === id) {
        clearTimeout(timer);
        rl.off('line', handler);
        resolve(msg);
      }
    };
    rl.on('line', handler);
    proc.stdin.write(JSON.stringify({ id, ...payload }) + '\n');
  });
}

// --- Test assertions -------------------------------------------------------

let passed = 0;
let failed = 0;

function check(label, condition, detail = '') {
  if (condition) {
    console.log(`  PASS  ${label}`);
    passed++;
  } else {
    console.error(`  FAIL  ${label}${detail ? ': ' + detail : ''}`);
    failed++;
  }
}

// --- Main -----------------------------------------------------------------

async function main() {
  // Track all requests received by each server.
  const authorizedLog = [];
  const unauthorizedLog = [];

  const serverA = await startServer(AUTHORIZED_PORT, (req, res) => {
    authorizedLog.push({ url: req.url, headers: { ...req.headers } });
    if (req.url === '/redirect-out') {
      res.writeHead(302, { Location: `${UNAUTHORIZED_ORIGIN}/landed` });
      res.end();
    } else if (req.url === '/redirect-in') {
      // Same-origin redirect (authorized → authorized).
      res.writeHead(302, { Location: `${AUTHORIZED_ORIGIN}/page` });
      res.end();
    } else {
      res.writeHead(200, { 'Content-Type': 'text/html' });
      // Embed a resource from the unauthorized server so we can confirm it is blocked.
      res.end('<html><body><img src="' + UNAUTHORIZED_ORIGIN + '/img.png"></body></html>');
    }
  });

  const serverB = await startServer(UNAUTHORIZED_PORT, (req, res) => {
    unauthorizedLog.push({ url: req.url, headers: { ...req.headers } });
    res.writeHead(200);
    res.end('unauthorized');
  });

  const { proc, rl } = await startPlaywright();

  try {
    // ── Test 1: Auth header reaches the authorized server ──────────────────
    authorizedLog.length = 0; unauthorizedLog.length = 0;
    console.log('\nTest 1: auth header delivery to authorized server');

    await sendRequest(proc, rl, {
      operation: 'snapshot',
      params: {
        url: `${AUTHORIZED_ORIGIN}/page`,
        auth: { type: 'bearer', token: 'test-token-abc' },
        authorized_origins: [AUTHORIZED_ORIGIN],
        assertions: []
      }
    });

    const pageReq = authorizedLog.find(r => r.url === '/page');
    check('authorized server received a request', !!pageReq);
    check(
      'authorized server received the Authorization header',
      pageReq?.headers?.['authorization'] === 'Bearer test-token-abc',
      `got: ${pageReq?.headers?.['authorization']}`
    );

    // ── Test 2: Unauthorized server receives no requests ───────────────────
    console.log('\nTest 2: unauthorized origin blocked');
    // The page at /page embeds an img from the unauthorized server.
    // With authorized_origins set, that image request must be aborted.
    check(
      'unauthorized server received no requests',
      unauthorizedLog.length === 0,
      `got ${unauthorizedLog.length} requests: ${unauthorizedLog.map(r => r.url).join(', ')}`
    );

    // ── Test 3: Cross-origin redirect from authorized → unauthorized ────────
    authorizedLog.length = 0; unauthorizedLog.length = 0;
    console.log('\nTest 3: cross-origin redirect blocked');

    await sendRequest(proc, rl, {
      operation: 'snapshot',
      params: {
        url: `${AUTHORIZED_ORIGIN}/redirect-out`,
        auth: { type: 'bearer', token: 'test-token-abc' },
        authorized_origins: [AUTHORIZED_ORIGIN],
        assertions: []
      }
    });

    check(
      'unauthorized server received no requests after cross-origin redirect',
      unauthorizedLog.length === 0,
      `got ${unauthorizedLog.length} requests: ${unauthorizedLog.map(r => r.url).join(', ')}`
    );

    // ── Test 4: Same-origin redirect is allowed ────────────────────────────
    authorizedLog.length = 0; unauthorizedLog.length = 0;
    console.log('\nTest 4: same-origin redirect allowed');

    await sendRequest(proc, rl, {
      operation: 'snapshot',
      params: {
        url: `${AUTHORIZED_ORIGIN}/redirect-in`,
        auth: { type: 'bearer', token: 'test-token-abc' },
        authorized_origins: [AUTHORIZED_ORIGIN],
        assertions: []
      }
    });

    const landedReq = authorizedLog.find(r => r.url === '/page');
    check('redirect destination was reached on the authorized server', !!landedReq);
    check(
      'auth header present on the redirect destination request',
      landedReq?.headers?.['authorization'] === 'Bearer test-token-abc',
      `got: ${landedReq?.headers?.['authorization']}`
    );

    // ── Test 5: Unauthenticated snapshot — no auth headers on any request ──
    authorizedLog.length = 0; unauthorizedLog.length = 0;
    console.log('\nTest 5: anonymous snapshot sends no auth headers');

    await sendRequest(proc, rl, {
      operation: 'snapshot',
      params: {
        url: `${AUTHORIZED_ORIGIN}/page`,
        assertions: []
        // no auth, no authorized_origins — open access
      }
    });

    const anyAuth = [...authorizedLog, ...unauthorizedLog].some(r => r.headers['authorization']);
    check('no authorization header sent on anonymous snapshot', !anyAuth);

  } finally {
    proc.kill();
    serverA.close();
    serverB.close();
  }

  console.log(`\n${passed + failed} checks: ${passed} passed, ${failed} failed`);
  if (failed > 0) process.exit(1);
}

main().catch(err => {
  console.error('\nFatal:', err.message);
  process.exit(1);
});
