// E2E: snapshot restore while web and native clients are connected.
// Run with the TEST server up (Tools/test-server.sh): VP=../videoproducer node Tools/snapshot-e2e.mjs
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
async function until(fn, ms = 5000) { const t = Date.now(); while (Date.now() - t < ms) { if (await fn()) return true; await sleep(50); } return false; }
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
await account(mail('sam'), 'Sam'); // never reuse the outsider account of security-e2e
const ws = (await api('GET', '/api/workspaces', null, alice)).json.data[0];
const project = (await api('POST', `/api/workspaces/${ws.id}/projects`, { name: 'Snapshot E2E' }, alice)).json.data;
const P = project.id;
const story = (await api('POST', `/api/projects/${P}/stories`, { name: 'S' }, alice)).json.data;
const scene = (await api('POST', `/api/stories/${story.id}/scenes`, { name: 'Sc' }, alice)).json.data;
const shot = (await api('POST', `/api/scenes/${scene.id}/shots`, { name: 'Shot 1' }, alice)).json.data;

// Audio track linked to the scene (used to break restore).
const wav = Buffer.alloc(44 + 1600); wav.write('RIFF', 0); wav.writeUInt32LE(36 + 1600, 4); wav.write('WAVEfmt ', 8);
wav.writeUInt32LE(16, 16); wav.writeUInt16LE(1, 20); wav.writeUInt16LE(1, 22); wav.writeUInt32LE(8000, 24); wav.writeUInt32LE(16000, 28);
wav.writeUInt16LE(2, 32); wav.writeUInt16LE(16, 34); wav.write('data', 36); wav.writeUInt32LE(1600, 40);
const form = new FormData(); form.append('sceneId', scene.id); form.append('file', new Blob([wav], { type: 'audio/wav' }), 'tone.wav');
const audioRes = await fetch(`${API}/api/projects/${P}/audio/upload`, { method: 'POST', headers: { Authorization: `Bearer ${alice}` }, body: form });
const audio = (await audioRes.json()).data;
check(audioRes.status < 300 && audio?.sceneId === scene.id, `audio track linked to scene (${audioRes.status})`);

// Native canvas client
const canvas = await new Promise((resolve) => {
  const sock = new WebSocket(`${WS}/native/canvas/${P}`, { headers: { Authorization: `Bearer ${alice}` } });
  const frames = []; sock.on('message', (d) => frames.push(JSON.parse(d.toString()))); sock.on('open', () => resolve({ sock, frames }));
});
const ids = { 'note-a': crypto.randomUUID(), 'note-b': crypto.randomUUID() };
const node = (key, text) => ({ ...rawNode(ids[key], text) });
const rawNode = (id, text) => ({ id, type: 'sticky_note', x: 0, y: 0, width: 200, height: 150, rotation: 0, zIndex: 1, locked: false, data: { text, color: 'yellow' } });
canvas.sock.send(JSON.stringify({ type: 'upsert', nodes: [node('note-a', 'A')] }));
await api('PATCH', `/api/projects/${P}/canvas`, { upsert: [node('note-a', 'A')], remove: [] }, alice);

// Web screenplay client
const script = (await api('POST', `/api/projects/${P}/scripts`, { name: 'Pilot' }, alice)).json.data;
const doc = new Y.Doc();
const web = new HocuspocusProvider({ url: `${WS}/yjs`, name: `screenplay-${script.id}`, document: doc, WebSocketPolyfill: WebSocket, token: alice });
await until(() => web.isSynced);
const frag = doc.getXmlFragment('default');
const setAction = (text) => doc.transact(() => {
  frag.delete(0, frag.length);
  const e = new Y.XmlElement('action'); const t = new Y.XmlText(); t.insert(0, text); e.insert(0, [t]); frag.insert(0, [e]);
});
const scriptText = () => frag.toArray().map((e) => e.toArray().map((c) => c.toString()).join('')).join('\n');
setAction('Version 1');
await sleep(3500); // Hocuspocus debounced store

const snap = await api('POST', `/api/projects/${P}/snapshots`, { name: 'Före ändringar' }, alice);
check(snap.status === 201, `snapshot created (${snap.status})`);

// Changes after the snapshot
canvas.sock.send(JSON.stringify({ type: 'upsert', nodes: [node('note-b', 'B')] }));
await api('PATCH', `/api/projects/${P}/canvas`, { upsert: [node('note-b', 'B')], remove: [] }, alice);
setAction('Version 2');
await api('PATCH', `/api/shots/${shot.id}`, { name: 'Shot 1 ändrad' }, alice);
const added = await api('POST', `/api/projects/${P}/members`, { email: mail('sam'), role: 'editor' }, alice);
check(added.status === 201, `sam added after snapshot (${added.status})`);
await sleep(3500);

canvas.frames.length = 0;
const restore = await api('POST', `/api/projects/${P}/snapshots/${snap.json.data.id}/restore`, null, alice);
check(restore.status === 200, `restore succeeds with a scene-linked audio track (${restore.status} ${restore.json?.error ?? ''})`);

check(await until(() => canvas.frames.some((f) => f.type === 'remove' && f.ids.includes(ids['note-b']))), 'native canvas client told to remove the post-snapshot node');
check(await until(() => scriptText() === 'Version 1'), `web screenplay shows restored text (${scriptText()})`);
const rest = (await api('GET', `/api/projects/${P}/canvas`, null, alice)).json.data;
check(rest.length === 1 && rest[0].id === ids['note-a'], `REST canvas restored (${rest.length})`);
const shots = (await api('GET', `/api/scenes/${scene.id}`, null, alice)).json.data;
const restoredShot = (shots.shots ?? []).find((s) => s.id === shot.id);
check(restoredShot?.name === 'Shot 1', `shot name restored (${restoredShot?.name})`);
const members = (await api('GET', `/api/projects/${P}/members`, null, alice)).json.data;
check(members.some((m) => m.user?.email === mail('sam')), 'membership unchanged by restore (sam still a member)');
const tracks = (await api('GET', `/api/projects/${P}/audio`, null, alice)).json.data;
check(tracks.find((t) => t.id === audio.id)?.sceneId === scene.id, 'audio track still linked to its scene');
await sleep(3500);
const stored = (await api('GET', `/api/projects/${P}/scripts`, null, alice)).json.data.find((s) => s.id === script.id);
check(JSON.stringify(stored).includes('Version 1') && !JSON.stringify(stored).includes('Version 2'), 'restored screenplay persisted (not overwritten by the live doc)');
const list = (await api('GET', `/api/projects/${P}/snapshots`, null, alice)).json.data;
check(list.some((s) => s.name.startsWith('Before restore')), 'auto-backup snapshot created');

// Branch merge reaches the live screenplay too.
const branch = await api('POST', `/api/scripts/${script.id}/branches`, { name: 'Alternativ' }, alice);
check(branch.status === 200 || branch.status === 201, `branch created (${branch.status})`);
setAction('Version 3');
check(await until(() => scriptText() === 'Version 3'), 'live text changed after branching');
const merged = await api('POST', `/api/scripts/${script.id}/branches/${branch.json.data.id}/merge`, null, alice);
check(merged.status === 200, `merge (${merged.status})`);
check(await until(() => scriptText() === 'Version 1'), `merge updated the live screenplay (${scriptText()})`);

canvas.sock.close(); web.destroy();
console.log(`\n${failures === 0 ? 'ALL PASSED' : `${failures} FAILED`}  (project ${P})`);
process.exit(failures ? 1 : 0);
