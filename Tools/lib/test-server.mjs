// The E2E scripts talk to the TEST server only (Tools/test-server.sh): they register throwaway
// accounts and send addresses like 169.254.169.254, so before anything else each of them asks
// the server who it is. A server whose `GET /health` does not say that the network guard is
// loaded and that its database is a test database is refused, and so is any address that is
// not this machine.
//
//   import { API, WS, requireTestServer } from './lib/test-server.mjs';
//   const server = await requireTestServer();   // exits 2 with the reason when it is not one
//
//   node Tools/lib/test-server.mjs --check [url]   # the same check from a shell (exit 0/2)
//
// FLIMMER_TEST_SERVER_URL overrides the address (default http://localhost:3998).
import { pathToFileURL } from 'node:url';

export const DEFAULT_API = 'http://localhost:3998';
export const API = (process.env.FLIMMER_TEST_SERVER_URL || DEFAULT_API).replace(/\/+$/, '');
export const WS = API.replace(/^http/, 'ws');

/** Why this address and this /health answer are not the test server; null when they are. Pure. */
export function testServerProblem(address, health) {
  let url;
  try { url = new URL(address); } catch { return `"${address}" is not an address`; }
  if (url.protocol !== 'http:' || !['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) {
    return `${url.origin} is not a server on this machine (http://localhost:<port>)`;
  }
  if (url.username || url.password) return 'the address carries a login';
  const info = health?.testServer;
  if (health?.name !== 'flimmer-server' || info === null || typeof info !== 'object') {
    return `the server on ${url.origin} does not say it is a test server (no "testServer" in GET /health)`;
  }
  if (info.networkGuard !== true) return `the server on ${url.origin} does not have the network guard loaded`;
  const database = typeof info.database === 'string' ? info.database : '';
  if (!(database === 'pglite:memory' || database === 'pglite:folder' || database.startsWith('flimmer_test'))) {
    return `the server on ${url.origin} runs against the database "${database}", not a test database`;
  }
  if (typeof info.uploadsDir !== 'string' || !info.uploadsDir.startsWith('/')) return `the server on ${url.origin} does not say where its uploads are`;
  return null;
}

/** The test server's own description, or the process ends (exit 2) before anything is sent. */
export async function requireTestServer(address = API) {
  let health = null;
  let problem = testServerProblem(address, { name: 'flimmer-server', testServer: { networkGuard: true, database: 'pglite:memory', uploadsDir: '/' } });
  if (!problem) {
    try {
      const res = await fetch(`${address}/health`, { signal: AbortSignal.timeout(5000), redirect: 'error' });
      health = await res.json();
    } catch (err) {
      problem = `no answer from ${address}/health (${err?.cause?.code ?? err?.name ?? 'error'})`;
    }
    problem ??= testServerProblem(address, health);
  }
  if (problem) {
    console.error(`REFUSED: ${problem}. The E2E scripts only talk to the test server: start it with Tools/test-server.sh.`);
    process.exit(2);
  }
  return health.testServer;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href && process.argv[2] === '--check') {
  const info = await requireTestServer((process.argv[3] || API).replace(/\/+$/, ''));
  console.log(`test server: network guard loaded, database ${info.database}`);
}
