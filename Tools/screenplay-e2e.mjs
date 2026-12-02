// E2E: web-style HocuspocusProvider <-> native screenplay bridge (/native/screenplay/:id).
// Run with the TEST server up (Tools/test-server.sh): VP=../videoproducer node Tools/screenplay-e2e.mjs
// Creates throwaway users native-e2e-*@spark.test; delete them afterwards.
const VP = process.env.VP ?? new URL('../../videoproducer', import.meta.url).pathname.replace(/\/$/, '');
const Y = await import(`${VP}/client/node_modules/yjs/dist/yjs.mjs`);
const { HocuspocusProvider } = await import(`${VP}/client/node_modules/@hocuspocus/provider/dist/hocuspocus-provider.esm.js`);
const { default: WebSocket } = await import(`${VP}/server/node_modules/ws/wrapper.mjs`);

// Only ever the test server (Tools/test-server.sh): refused before anything is sent otherwise.
import { API, WS, requireTestServer } from './lib/test-server.mjs';
const TEST_SERVER = await requireTestServer();
let failures = 0;
const check = (ok, label) => { console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}`); if (!ok) failures++; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(fn, ms = 4000) { const t = Date.now(); while (Date.now() - t < ms) { if (fn()) return true; await sleep(25); } return false; }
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
  return r.json.tokens.accessToken;
}

const alice = await account(mail('alice'), 'Alice');
const bob = await account(mail('bob'), 'Bob');
const ws = (await api('GET', '/api/workspaces', null, alice)).json.data[0];
const project = (await api('POST', `/api/workspaces/${ws.id}/projects`, { name: 'Screenplay E2E' }, alice)).json.data;
const script = (await api('POST', `/api/projects/${project.id}/scripts`, { name: 'Pilot' }, alice)).json.data;

// Web client
const doc = new Y.Doc();
const web = new HocuspocusProvider({ url: `${WS}/yjs`, name: `screenplay-${script.id}`, document: doc, WebSocketPolyfill: WebSocket, token: alice });
await until(() => web.isSynced, 6000);
check(web.isSynced, 'web provider synced');
const frag = doc.getXmlFragment('default');
const el = (type, text, attrs = {}) => { const e = new Y.XmlElement(type); for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v); const t = new Y.XmlText(); t.insert(0, text); e.insert(0, [t]); return e; };
doc.transact(() => frag.insert(0, [
  el('sceneHeading', 'INT. KÖK - NATT', { intExt: 'INT', location: 'KÖK', timeOfDay: 'NATT' }),
  el('action', 'Anna står vid fönstret.'),
  el('character', 'ANNA'),
  el('dialogue', 'Han kommer inte.'),
]));
// Bold "fönstret" in the action block, like a TipTap mark.
frag.get(1).get(0).format(14, 8, { bold: true });
const webBlocks = () => frag.toArray().map((e) => ({ type: e.nodeName, text: e.toArray().map((c) => c.toString().replace(/<[^>]+>/g, '')).join('') }));

// Native client
function native(token, id = script.id) {
  return new Promise((resolve) => {
    const sock = new WebSocket(`${WS}/native/screenplay/${id}`, token ? { headers: { Authorization: `Bearer ${token}` } } : {});
    const frames = [];
    sock.on('message', (d) => frames.push(JSON.parse(d.toString())));
    sock.on('open', () => resolve({ sock, frames }));
    sock.on('unexpected-response', (_q, res) => resolve({ status: res.statusCode }));
    sock.on('error', () => {});
  });
}
const n = await native(alice);
const lastSnapshot = () => [...n.frames].reverse().find((f) => f.type === 'snapshot');
await until(() => lastSnapshot()?.blocks?.length === 4);
const snap = lastSnapshot();
check(snap?.blocks?.map((b) => b.type).join() === 'sceneHeading,action,character,dialogue', 'native snapshot has web blocks in order');
check(snap?.blocks?.[0]?.attrs?.location === 'KÖK', 'block attributes come through');
check(snap?.blocks?.[1]?.text === 'Anna står vid fönstret.', 'marked text is flattened to plain text');

// Native edits: append to action (outside the bold range), retype dialogue, insert a parenthetical.
let seq = 0;
const sendOps = (ops) => { seq += 1; n.sock.send(JSON.stringify({ type: 'ops', seq, ops })); return seq; };
const s1 = sendOps([
  { op: 'set', index: 1, old: 'Anna står vid fönstret.', type: 'action', text: 'Anna står vid fönstret. Regnet slår mot rutan.' },
  { op: 'insert', index: 3, type: 'parenthetical', text: '(tyst)' },
]);
check(await until(() => n.frames.some((f) => f.type === 'ack' && f.seq === s1)), 'native ops acknowledged');
check(await until(() => frag.length === 5 && webBlocks()[3].type === 'parenthetical'), 'web sees inserted parenthetical');
check(webBlocks()[1].text === 'Anna står vid fönstret. Regnet slår mot rutan.', 'web sees appended action text');
const delta = frag.get(1).get(0).toDelta();
check(delta.some((d) => d.insert === 'fönstret' && d.attributes?.bold), "web's bold mark survives native edit");

// Concurrent typing in different blocks.
n.frames.length = 0;
frag.get(0).get(0).insert(frag.get(0).get(0).length, ' (FORTS.)');
const s2 = sendOps([{ op: 'set', index: 4, old: 'Han kommer inte.', type: 'dialogue', text: 'Han kommer aldrig.' }]);
await until(() => n.frames.some((f) => f.type === 'ack' && f.seq === s2));
check(await until(() => lastSnapshot()?.blocks?.[0]?.text === 'INT. KÖK - NATT (FORTS.)'), 'native receives remote web typing');
check(await until(() => webBlocks()[4].text === 'Han kommer aldrig.'), 'concurrent edits in different blocks both kept');
check(lastSnapshot()?.ack >= 1, 'snapshot carries ack watermark');

// Type change and delete.
const s3 = sendOps([{ op: 'set', index: 2, old: 'ANNA', type: 'transition', text: 'CUT TO:' }, { op: 'delete', index: 3, old: '(tyst)' }]);
await until(() => n.frames.some((f) => f.type === 'ack' && f.seq === s3));
check(await until(() => webBlocks().map((b) => b.type).join() === 'sceneHeading,action,transition,dialogue'), 'type change + delete reach web');

// Conflict: stale "old" text is rejected atomically.
n.frames.length = 0;
const before = JSON.stringify(webBlocks());
const s4 = sendOps([{ op: 'set', index: 0, old: 'INT. KÖK - NATT (FORTS.)', type: 'sceneHeading', text: 'EXT. GATA - DAG' }, { op: 'set', index: 1, old: 'stale text', type: 'action', text: 'x' }]);
check(await until(() => n.frames.some((f) => f.type === 'conflict' && f.seq === s4)), 'stale edit reported as conflict');
check(await until(() => n.frames.some((f) => f.type === 'snapshot')), 'conflict is followed by a fresh snapshot');
await sleep(300);
check(JSON.stringify(webBlocks()) === before, 'failed batch leaves document untouched');

// Persistence: after everyone leaves, the doc is stored as JSON on the script.
n.sock.close(); web.destroy();
await sleep(2500);
const stored = (await api('GET', `/api/projects/${project.id}/scripts`, null, alice)).json.data.find((s) => s.id === script.id);
check(JSON.stringify(stored?.screenplayJson ?? {}).includes('Han kommer aldrig.'), 'document persisted to scripts.screenplay_json');

// Auth
check((await native(null)).status === 401, 'no token -> 401');
check((await native(bob)).status === 403, 'non-member -> 403');
check((await native(alice, '00000000-0000-0000-0000-000000000000')).status === 404, 'unknown script -> 404');

console.log(`\n${failures === 0 ? 'ALL PASSED' : failures + ' FAILED'}`);
process.exit(failures ? 1 : 0);
