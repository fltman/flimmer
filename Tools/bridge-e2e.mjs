// End-to-end test: web-style y-websocket client <-> native JSON bridge client.
// Run with the TEST server up (Tools/test-server.sh): VP=../videoproducer node Tools/bridge-e2e.mjs
const VP = process.env.VP ?? new URL('../../videoproducer', import.meta.url).pathname.replace(/\/$/, '');
const Y = await import(`${VP}/client/node_modules/yjs/dist/yjs.mjs`);
const { WebsocketProvider } = await import(`${VP}/client/node_modules/y-websocket/src/y-websocket.js`);
const { default: WebSocket } = await import(`${VP}/server/node_modules/ws/wrapper.mjs`);

// Only ever the test server (Tools/test-server.sh): refused before anything is sent otherwise.
import { API, WS, requireTestServer } from './lib/test-server.mjs';
const TEST_SERVER = await requireTestServer();
let failures = 0;
const check = (ok, label) => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}`); if (!ok) failures++; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(fn, ms = 3000) { const t = Date.now(); while (Date.now() - t < ms) { if (fn()) return true; await sleep(25); } return false; }

async function api(method, path, body, token) {
  const res = await fetch(API + path, { method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined });
  return { status: res.status, json: await res.json().catch(() => null) };
}
// E2E_NS namespaces the throwaway accounts (Tools/check.sh sets it so its cleanup only removes its own).
const mail = (who) => `native-e2e-${process.env.E2E_NS ?? ''}${who}@spark.test`;
async function account(email, name) {
  const password = 'native-e2e-password';
  let r = await api('POST', '/api/auth/login', { email, password });
  if (r.status !== 200) r = await api('POST', '/api/auth/register', { email, password, name });
  return { token: r.json.tokens.accessToken, user: r.json.user };
}

const alice = await account(mail('alice'), 'Alice (web)');
const bob = await account(mail('bob'), 'Bob (outsider)');
const ws = (await api('GET', '/api/workspaces', null, alice.token)).json.data[0];
const project = (await api('POST', `/api/workspaces/${ws.id}/projects`, { name: `Native E2E ${new Date().toISOString()}` }, alice.token)).json.data;
console.log('project', project.id);

// Web client (exactly how the React app connects).
const doc = new Y.Doc();
const web = new WebsocketProvider(`${WS}/yjs`, `project-${project.id}`, doc, { WebSocketPolyfill: WebSocket, params: { token: alice.token } });
web.awareness.setLocalState({ user: { name: 'Alice (web)', color: '#4ECDC4' }, cursor: { x: 1, y: 2 }, selection: [], canvasId: null });
await until(() => web.synced);
const yNodes = doc.getMap('nodes');
yNodes.set('pre', JSON.stringify({ id: 'pre', type: 'sticky_note', x: 0, y: 0, width: 200, height: 150, rotation: 0, zIndex: 1, locked: false, data: { text: 'before native joined', color: 'yellow' } }));

// Native client.
function nativeConnect(token, projectId = project.id) {
  return new Promise((resolve) => {
    const sock = new WebSocket(`${WS}/native/canvas/${projectId}`, token ? { headers: { Authorization: `Bearer ${token}` } } : {});
    const frames = [];
    sock.on('message', (d) => frames.push(JSON.parse(d.toString())));
    sock.on('open', () => resolve({ sock, frames }));
    sock.on('unexpected-response', (_req, res) => resolve({ status: res.statusCode }));
    sock.on('error', () => {});
  });
}
const native = await nativeConnect(alice.token);
check(!!native.sock, 'native connects with Bearer token');
await until(() => native.frames.some((f) => f.type === 'snapshot'));
const snap = native.frames.find((f) => f.type === 'snapshot');
check(snap?.nodes?.some((n) => n.id === 'pre'), 'snapshot contains node created on the web');
check(snap?.role === 'owner', `snapshot reports role (${snap?.role})`);
await until(() => native.frames.some((f) => f.type === 'presence'));
const webPresence = native.frames.filter((f) => f.type === 'presence').flatMap((f) => f.updated).find((u) => u.state?.user?.name === 'Alice (web)');
check(webPresence?.state?.cursor?.x === 1, 'native sees web cursor via awareness');

// web -> native
yNodes.set('w1', JSON.stringify({ id: 'w1', type: 'text_label', x: 5, y: 5, width: 100, height: 30, rotation: 0, zIndex: 2, locked: false, data: { text: 'from web' } }));
check(await until(() => native.frames.some((f) => f.type === 'upsert' && f.nodes.some((n) => n.id === 'w1' && n.data.text === 'from web'))), 'web edit reaches native');

// native -> web
const n1 = { id: `n1-${Date.now()}`, type: 'sticky_note', x: 300, y: 40, width: 200, height: 150, rotation: 0, zIndex: 3, locked: false, data: { text: 'from Mac', color: 'green' } };
const before = native.frames.length;
native.sock.send(JSON.stringify({ type: 'upsert', nodes: [n1] }));
check(await until(() => yNodes.has(n1.id) && JSON.parse(yNodes.get(n1.id)).data.text === 'from Mac'), 'native edit reaches web (Y.Map value is a JSON string)');
await sleep(200);
check(!native.frames.slice(before).some((f) => f.type === 'upsert' && f.nodes.some((n) => n.id === n1.id)), 'native edit is not echoed back to sender');

// presence native -> web
native.sock.send(JSON.stringify({ type: 'presence', state: { user: { name: 'Bea (Mac)', color: '#FF6B6B', avatar: null }, cursor: { x: 42, y: 7 }, selection: [n1.id], canvasId: null } }));
const macState = () => [...web.awareness.getStates().values()].find((s) => s?.user?.name === 'Bea (Mac)');
check(await until(() => macState()?.cursor?.x === 42), 'web sees Mac cursor via awareness');

// remove native -> web
native.sock.send(JSON.stringify({ type: 'remove', ids: ['w1'] }));
check(await until(() => !yNodes.has('w1')), 'native delete reaches web');

// disconnect clears Mac presence on web
native.sock.close();
check(await until(() => !macState()), 'Mac cursor disappears on web after disconnect');

// auth
check((await nativeConnect(null)).status === 401, 'no token -> 401');
check((await nativeConnect('garbage')).status === 401, 'invalid token -> 401');
check((await nativeConnect(bob.token)).status === 403, 'non-member -> 403');
check((await nativeConnect(alice.token, 'not-a-uuid')).status === 403, 'malformed project id -> 403');

// PATCH delta save
const keepId = `keep-${Date.now()}`;
const keep = { id: keepId, type: 'sticky_note', x: 0, y: 0, width: 1, height: 1, rotation: 0, zIndex: 0, locked: false, data: {} };
await api('PUT', `/api/projects/${project.id}/canvas`, { nodes: [keep] }, alice.token);
let r = await api('PATCH', `/api/projects/${project.id}/canvas`, { upsert: [n1], remove: [] }, alice.token);
check(r.status === 200 && r.json.data.upserted === 1, 'PATCH upsert ok');
let ids = (await api('GET', `/api/projects/${project.id}/canvas`, null, alice.token)).json.data.map((n) => n.id).sort();
check(JSON.stringify(ids) === JSON.stringify([keepId, n1.id].sort()), `PATCH keeps unrelated nodes (${ids})`);
r = await api('PATCH', `/api/projects/${project.id}/canvas`, { remove: [n1.id] }, alice.token);
ids = (await api('GET', `/api/projects/${project.id}/canvas`, null, alice.token)).json.data.map((n) => n.id);
check(JSON.stringify(ids) === JSON.stringify([keepId]), 'PATCH remove deletes only listed node');
check((await api('PATCH', `/api/projects/${project.id}/canvas`, { upsert: [n1] }, bob.token)).status === 403, 'PATCH by non-member -> 403');
check((await api('PATCH', `/api/projects/${project.id}/canvas`, { upsert: [{ id: 'x' }] }, alice.token)).status === 400, 'PATCH invalid node -> 400');

web.destroy();
console.log(`\n${failures === 0 ? 'ALL PASSED' : failures + ' FAILED'}  (project ${project.id})`);
process.exit(failures ? 1 : 0);
