// Security E2E: unauthenticated / non-member / viewer access to WebSockets and REST.
// Run with the TEST server up (Tools/test-server.sh): VP=../videoproducer node Tools/security-e2e.mjs
// Creates throwaway users native-e2e-*@spark.test; clean up with cleanup-test-users.sql.
const VP = process.env.VP ?? new URL('../../videoproducer', import.meta.url).pathname.replace(/\/$/, '');
const Y = await import(`${VP}/client/node_modules/yjs/dist/yjs.mjs`);
const { WebsocketProvider } = await import(`${VP}/client/node_modules/y-websocket/src/y-websocket.js`);
const { HocuspocusProvider } = await import(`${VP}/client/node_modules/@hocuspocus/provider/dist/hocuspocus-provider.esm.js`);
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
function wsStatus(url, headers = {}) {
  return new Promise((resolve) => {
    const s = new WebSocket(url, { headers });
    s.on('open', () => { s.close(); resolve(101); });
    s.on('unexpected-response', (_q, res) => resolve(res.statusCode));
    s.on('error', () => resolve(-1));
  });
}

const owner = await account(mail('alice'), 'Alice');
const viewer = await account(mail('vera'), 'Vera');
const outsider = await account(mail('oscar'), 'Oscar (outsider)');
const ws = (await api('GET', '/api/workspaces', null, owner.token)).json.data[0];
// Guard: the outsider must not belong to the owner's workspace (another test could have added
// them), otherwise "denied" checks would turn into real requests — including paid generation.
if ((await api('GET', '/api/workspaces', null, outsider.token)).json.data.some((w) => w.id === ws.id)) {
  console.error('ABORT: outsider is a member of the owner workspace; clean up test users first.');
  process.exit(2);
}
const project = (await api('POST', `/api/workspaces/${ws.id}/projects`, { name: 'Security E2E' }, owner.token)).json.data;
const added = await api('POST', `/api/projects/${project.id}/members`, { email: mail('vera'), role: 'viewer' }, owner.token);
check(added.status < 300, `viewer added to project (${added.status})`);
const script = (await api('POST', `/api/projects/${project.id}/scripts`, { name: 'S' }, owner.token)).json.data;

// --- Canvas y-websocket
const canvasUrl = `${WS}/yjs/project-${project.id}`;
check(await wsStatus(canvasUrl) === 401, 'canvas yjs: no token -> 401');
check(await wsStatus(`${canvasUrl}?token=${outsider.token}`) === 403, 'canvas yjs: non-member -> 403');
check(await wsStatus(`${WS}/yjs/anything-else?token=${owner.token}`) === 404, 'canvas yjs: unknown doc -> 404');

const ownerDoc = new Y.Doc();
const ownerProv = new WebsocketProvider(`${WS}/yjs`, `project-${project.id}`, ownerDoc, { WebSocketPolyfill: WebSocket, params: { token: owner.token }, disableBc: true });
await until(() => ownerProv.synced);
ownerDoc.getMap('nodes').set('a', JSON.stringify({ id: 'a', type: 'sticky_note', x: 0, y: 0, width: 1, height: 1, data: {} }));
const viewerDoc = new Y.Doc();
const viewerProv = new WebsocketProvider(`${WS}/yjs`, `project-${project.id}`, viewerDoc, { WebSocketPolyfill: WebSocket, params: { token: viewer.token }, disableBc: true });
check(await until(() => viewerDoc.getMap('nodes').has('a')), 'canvas yjs: viewer can read');
viewerDoc.getMap('nodes').set('evil', JSON.stringify({ id: 'evil', type: 'sticky_note' }));
await sleep(500);
check(!ownerDoc.getMap('nodes').has('evil'), 'canvas yjs: viewer edits are not applied');
// Viewer cursor shows for owner, and disappears when the viewer leaves (awareness cleanup fix).
viewerProv.awareness.setLocalState({ user: { name: 'Vera' }, cursor: { x: 1, y: 1 } });
check(await until(() => [...ownerProv.awareness.getStates().values()].some((s) => s?.user?.name === 'Vera')), 'canvas yjs: viewer presence visible');
viewerProv.destroy();
check(await until(() => ![...ownerProv.awareness.getStates().values()].some((s) => s?.user?.name === 'Vera'), 5000), 'canvas yjs: presence removed on disconnect');
ownerProv.destroy();

// --- Screenplay Hocuspocus
async function hocus(token) {
  const doc = new Y.Doc();
  let failed = false;
  const p = new HocuspocusProvider({ url: `${WS}/yjs`, name: `screenplay-${script.id}`, document: doc, WebSocketPolyfill: WebSocket, token,
    onAuthenticationFailed: () => { failed = true; } });
  await until(() => p.isSynced || failed, 4000);
  return { p, doc, failed, synced: p.isSynced };
}
const h0 = await hocus(''); check(h0.failed && !h0.synced, 'screenplay: no token -> auth failed'); h0.p.destroy();
const h1 = await hocus(outsider.token); check(h1.failed && !h1.synced, 'screenplay: non-member -> auth failed'); h1.p.destroy();
const h2 = await hocus(owner.token); check(h2.synced, 'screenplay: owner syncs');
const h3 = await hocus(viewer.token); check(h3.synced, 'screenplay: viewer syncs');
const vEl = new Y.XmlElement('action'); const vt = new Y.XmlText(); vt.insert(0, 'viewer wrote'); vEl.insert(0, [vt]);
h3.doc.getXmlFragment('default').insert(0, [vEl]);
await sleep(600);
check(h2.doc.getXmlFragment('default').length === 0, 'screenplay: viewer edits are not applied');
h2.p.destroy(); h3.p.destroy();

// --- Events socket
function events(token, workspaceId) {
  return new Promise((resolve) => {
    const s = new WebSocket(`${WS}/ws/events?${token ? `token=${token}&` : ''}workspaceId=${workspaceId}`);
    const frames = [];
    s.on('message', (d) => frames.push(JSON.parse(d.toString())));
    s.on('close', (code) => resolve({ closed: code, frames }));
    setTimeout(() => { s.close(); resolve({ closed: null, frames }); }, 800);
  });
}
check((await events(null, ws.id)).closed === 4001, 'events: no token -> closed 4001');
const outsiderEvents = await events(outsider.token, ws.id);
check(outsiderEvents.frames.some((f) => f.type === 'error'), 'events: non-member subscribe refused');

// --- REST
const T = { owner: owner.token, viewer: viewer.token, outsider: outsider.token };
const P = project.id;
const story = (await api('POST', `/api/projects/${P}/stories`, { name: 'S' }, T.owner)).json.data;
const scene = (await api('POST', `/api/stories/${story.id}/scenes`, { name: 'Sc' }, T.owner)).json.data;
const shot = (await api('POST', `/api/scenes/${scene.id}/shots`, { name: 'Sh' }, T.owner)).json.data;
const character = (await api('POST', `/api/projects/${P}/characters`, { name: 'C' }, T.owner)).json.data;
const crew = (await api('POST', `/api/projects/${P}/crew`, { name: 'K', department: 'camera', role: 'dp' }, T.owner)).json.data;
const day = (await api('POST', `/api/projects/${P}/shoot-days`, { dayNumber: 1 }, T.owner)).json.data;
// Outsider's own workspace + project (to try cross-tenant references).
const ows = (await api('GET', '/api/workspaces', null, T.outsider)).json.data[0];
const oproject = (await api('POST', `/api/workspaces/${ows.id}/projects`, { name: 'Outsider' }, T.outsider)).json.data;
const ostory = (await api('POST', `/api/projects/${oproject.id}/stories`, { name: 'OS' }, T.outsider)).json.data;
const oscene = (await api('POST', `/api/stories/${ostory.id}/scenes`, { name: 'OSc' }, T.outsider)).json.data;
const oshot = (await api('POST', `/api/scenes/${oscene.id}/shots`, { name: 'OSh' }, T.outsider)).json.data;

const denied = (s) => s === 403 || s === 404;
async function matrix(label, method, path, body, { viewerCanWrite = false } = {}) {
  const isRead = method === 'GET';
  const o = await api(method, path, body, T.outsider);
  check(denied(o.status), `${label}: outsider denied (${o.status})`);
  const v = await api(method, path, body, T.viewer);
  if (isRead || viewerCanWrite) check(v.status < 400, `${label}: viewer allowed (${v.status})`);
  else check(v.status === 403, `${label}: viewer refused (${v.status})`);
}

await matrix('GET project', 'GET', `/api/projects/${P}`);
await matrix('PATCH project', 'PATCH', `/api/projects/${P}`, { name: 'hacked' });
await matrix('GET canvas', 'GET', `/api/projects/${P}/canvas`);
await matrix('PUT canvas', 'PUT', `/api/projects/${P}/canvas`, { nodes: [] });
await matrix('GET scene', 'GET', `/api/scenes/${scene.id}`);
await matrix('POST shot', 'POST', `/api/scenes/${scene.id}/shots`, { name: 'x' });
await matrix('PATCH shot', 'PATCH', `/api/shots/${shot.id}`, { name: 'x' });
await matrix('GET takes', 'GET', `/api/shots/${shot.id}/takes`);
await matrix('GET characters', 'GET', `/api/projects/${P}/characters`);
await matrix('PATCH character', 'PATCH', `/api/characters/${character.id}`, { name: 'x' });
await matrix('GET crew', 'GET', `/api/projects/${P}/crew`);
await matrix('DELETE crew', 'DELETE', `/api/crew/${crew.id}`);
await matrix('GET shoot days', 'GET', `/api/projects/${P}/shoot-days`);
await matrix('PATCH shoot day', 'PATCH', `/api/shoot-days/${day.id}`, { notes: 'x' });
await matrix('GET scripts', 'GET', `/api/projects/${P}/scripts`);
await matrix('GET script versions', 'GET', `/api/scripts/${script.id}/versions`);
await matrix('GET audio', 'GET', `/api/projects/${P}/audio`);
await matrix('GET assets', 'GET', `/api/workspaces/${ws.id}/assets`);
await matrix('GET generations', 'GET', `/api/workspaces/${ws.id}/generations`);
await matrix('GET settings', 'GET', `/api/workspaces/${ws.id}/settings`);
await matrix('GET models', 'GET', `/api/ai/models?workspaceId=${ws.id}`);
await matrix('GET dood', 'GET', `/api/projects/${P}/dood`);
await matrix('comments on shot', 'GET', `/api/comments?targetType=shot&targetId=${shot.id}`);
await matrix('POST comment (viewer may comment)', 'POST', `/api/comments`, { targetType: 'shot', targetId: shot.id, content: 'hej' }, { viewerCanWrite: true });

// Owner still works.
check((await api('PATCH', `/api/shots/${shot.id}`, { name: 'Owner edit' }, T.owner)).status === 200, 'owner can edit shot');
check((await api('GET', `/api/projects/${P}/canvas`, null, T.owner)).status === 200, 'owner can read canvas');

// Body-supplied ids from another tenant.
const gen = await api('POST', '/api/ai/generate', { prompt: 'x', model: 'native-e2e-no-such-model', width: 1024, height: 1024, workspaceId: ws.id }, T.outsider);
check(gen.status === 403, `generate on another workspace's keys refused (${gen.status})`);
const sh = await api('POST', '/api/share', { projectId: P }, T.outsider);
check(sh.status === 403, `share link for another project refused (${sh.status})`);
const fb = await api('GET', `/api/projects/${P}/feedback`, null, T.outsider);
check(fb.status === 403, `client feedback of another project refused (${fb.status})`);
const sched = await api('POST', `/api/shoot-days/${day.id}/scenes`, { sceneIds: [oscene.id] }, T.owner);
check(denied(sched.status), `scheduling another project's scene refused (${sched.status})`);
const cross = await api('POST', `/api/shots/${oshot.id}/takes`, { url: '/x.png' }, T.owner);
check(denied(cross.status), `owner can't add takes in a foreign project (${cross.status})`);
const presence = await api('POST', '/api/presence/heartbeat', { workspaceId: ws.id, currentPage: 'x' }, T.outsider);
check(presence.status === 403, `presence into another workspace refused (${presence.status})`);
const w3d = await api('GET', `/api/world3d/models?workspaceId=${ws.id}`, null, T.outsider);
check(w3d.status === 403, `3D models of another workspace refused (${w3d.status})`);

// Member-id scoping (owner of the outsider project tries to remove a member of ours).
const ourMembers = (await api('GET', `/api/projects/${P}/members`, null, T.owner)).json.data;
const veraMember = ourMembers.find((m) => m.user?.email === mail('vera'));
const rm = await api('DELETE', `/api/projects/${oproject.id}/members/${veraMember.id}`, null, T.outsider);
check(rm.status === 404, `removing a member of another project via own project refused (${rm.status})`);
check((await api('GET', `/api/projects/${P}/members`, null, T.owner)).json.data.some((m) => m.id === veraMember.id), 'member still present');

// Multipart uploads: form fields are checked after multer, refused uploads leave no file.
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==', 'base64');
async function upload(path, fields, fileField, name, type, token) {
  const form = new FormData();
  for (const [k, v] of Object.entries(fields)) form.append(k, v);
  form.append(fileField, new Blob([PNG], { type }), name);
  const res = await fetch(API + path, { method: 'POST', headers: { Authorization: `Bearer ${token}` }, body: form });
  return { status: res.status, json: await res.json().catch(() => null) };
}
// The TEST server's own uploads folder (GET /health says where), never the server checkout's.
const userDir = `${TEST_SERVER.uploadsDir}/user`;
(await import('fs')).mkdirSync(userDir, { recursive: true });
const { readdirSync } = await import('fs');
const before = readdirSync(userDir).length;
// A successful /api/assets/upload starts a paid vision analysis, so this suite never makes one.
// As a safety net for the refusal checks below, the workspace's vision model is a fake name:
// should a refused upload ever slip through, the provider rejects the model instead of billing.
const vis = await api('PATCH', `/api/workspaces/${ws.id}/settings`, { defaultVisionModel: 'native-e2e-no-such-vision-model' }, T.owner);
check(vis.status === 200, `fake vision model set on the test workspace (${vis.status})`);
const up1 = await upload('/api/assets/upload', { workspaceId: ws.id }, 'files', 'x.png', 'image/png', T.outsider);
check(up1.status === 403, `outsider asset upload into our workspace refused (${up1.status})`);
const up2 = await upload('/api/assets/upload', { workspaceId: ws.id }, 'files', 'x.png', 'image/png', T.viewer);
check(up2.status === 403, `viewer asset upload refused (${up2.status})`);
const up3 = await upload('/api/assets/upload', {}, 'files', 'x.png', 'image/png', T.owner);
check(up3.status === 400, `asset upload without workspace -> 400 (${up3.status})`);
await new Promise((r) => setTimeout(r, 300));
check(readdirSync(userDir).length === before, 'refused uploads left no files');
// Our own image under /uploads without an asset upload: the (free) avatar upload.
const up4 = await upload('/api/auth/avatar', {}, 'avatar', 'x.png', 'image/png', T.owner);
check(up4.status === 200, `owner avatar upload allowed (${up4.status})`);
const up5 = await upload('/api/assets/upload', { workspaceId: ws.id, projectId: oproject.id }, 'files', 'x.png', 'image/png', T.owner);
check(up5.status === 403 || up5.status === 404, `asset upload tagged with a foreign project refused (${up5.status})`);
const au = await upload(`/api/projects/${P}/audio/upload`, { name: 'a' }, 'file', 'a.wav', 'audio/wav', T.viewer);
check(au.status === 403, `viewer audio upload refused (${au.status})`);
const au2 = await upload(`/api/projects/${P}/audio/upload`, { sceneId: oscene.id }, 'file', 'a.wav', 'audio/wav', T.owner);
check(au2.status === 403 || au2.status === 404, `audio upload tagged with a foreign scene refused (${au2.status})`);
const w3 = await upload('/api/world3d/upload', { workspaceId: ws.id }, 'file', 'm.ply', 'application/octet-stream', T.outsider);
check(w3.status === 403, `outsider 3D upload into our workspace refused (${w3.status})`);

// Server-side fetches: only uploads or public hosts, no local files or internal network.
const ownUpload = up4.json?.data?.avatarUrl ?? up4.json?.data?.user?.avatarUrl ?? up4.json?.avatarUrl;
check(typeof ownUpload === 'string' && ownUpload.startsWith('/uploads/'), `own upload url (${ownUpload})`);
const pal = await api('POST', '/api/palette/extract', { imageUrl: ownUpload, numColors: 3 }, T.owner);
check(pal.status === 200, `palette from an upload works (${pal.status})`);
for (const bad of [`${API}/health`, 'http://169.254.169.254/latest/meta-data', 'file:///etc/passwd', '/uploads/../package.json', '/etc/hosts']) {
  const r = await api('POST', '/api/palette/extract', { imageUrl: bad, numColors: 3 }, T.owner);
  check(r.status === 400, `palette refuses ${bad} (${r.status})`);
}
// @mentions only reach workspace members; comments with a foreign workspaceId notify nobody.
const cm = await api('POST', '/api/comments', { targetType: 'shot', targetId: shot.id, content: `@${mail('bob')} hej`, workspaceId: ows.id }, T.owner);
check(cm.status === 403, `comment claiming a foreign workspace refused (${cm.status})`);

// Phase 6 server fixes.
const psd1 = await api('POST', '/api/psd-link/send', { nodeId: 'n1', imageUrl: '/uploads/../.env', workspaceId: ws.id }, T.owner);
check(psd1.status === 400, `psd-link refuses ../ paths (${psd1.status})`);
const psd2 = await api('POST', '/api/psd-link/send', { nodeId: '../../evil', imageUrl: ownUpload, workspaceId: ws.id }, T.owner);
check(psd2.status === 400, `psd-link refuses path-like node ids (${psd2.status})`);
const psd3 = await api('POST', '/api/psd-link/send', { nodeId: 'n2', imageUrl: 'http://169.254.169.254/latest', workspaceId: ws.id }, T.owner);
check(psd3.status === 400, `psd-link refuses internal hosts (${psd3.status})`);
const comfy = await api('POST', '/api/comfyui/connect', { url: 'ws://internal.example:8188/ws' }, T.owner);
// Changing the bridge is for the SERVER's administrator (SERVER_ADMIN_EMAILS), asked before the
// host is looked at: a workspace owner is refused 403 `server_admin_required` whatever the host
// (server/src/routes/comfyui.ts). The host list (COMFYUI_ALLOWED_HOSTS) is the server's own test.
check(comfy.status === 403 && comfy.json?.code === 'server_admin_required', `comfyui connect is for the server's administrator (${comfy.status} ${comfy.json?.code})`);
// Same owner, two projects: one request may not mix them.
const p2 = (await api('POST', `/api/workspaces/${ws.id}/projects`, { name: 'Second' }, T.owner)).json.data;
const st2 = (await api('POST', `/api/projects/${p2.id}/stories`, { name: 'S2' }, T.owner)).json.data;
const sc2 = (await api('POST', `/api/stories/${st2.id}/scenes`, { name: 'Sc2' }, T.owner)).json.data;
const mix = await api('POST', `/api/shoot-days/${day.id}/scenes`, { sceneIds: [sc2.id] }, T.owner);
check(mix.status === 403 || mix.status === 404, `scheduling a scene from the owner's other project refused (${mix.status})`);
const viewerLLM = await api('POST', `/api/projects/${P}/screenplay/analyze`, { content: 'x' }, T.viewer);
check(viewerLLM.status === 403, `viewer can't start paid screenplay analysis (${viewerLLM.status})`);

// Radio plays / animatics: a linked radio play must be from the animatic's project.
const rpOwn = (await api('POST', `/api/projects/${P}/radio-play`, { name: 'R', sceneIds: [scene.id] }, T.owner)).json.data;
const rpOther = (await api('POST', `/api/projects/${p2.id}/radio-play`, { name: 'R2', sceneIds: [sc2.id] }, T.owner)).json.data;
const rpForeign = (await api('POST', `/api/projects/${oproject.id}/radio-play`, { name: 'RO', sceneIds: [oscene.id] }, T.outsider)).json.data;
const anim = (await api('POST', `/api/projects/${P}/animatic`, { name: 'A', sceneIds: [scene.id], radioPlayId: rpOwn.id }, T.owner)).json.data;
const an1 = await api('PATCH', `/api/animatics/${anim.id}`, { radioPlayId: rpOther.id }, T.owner);
check(denied(an1.status), `animatic can't link a radio play of the owner's other project (${an1.status})`);
const an2 = await api('PATCH', `/api/animatics/${anim.id}`, { radioPlayId: rpForeign.id }, T.owner);
check(denied(an2.status), `animatic can't link a foreign tenant's radio play (${an2.status})`);
const an3 = await api('PATCH', `/api/animatics/${anim.id}`, { radioPlayId: null }, T.owner);
check(an3.status === 200 && an3.json?.data?.radioPlayId === null, `animatic radio play can be cleared (${an3.status})`);
const an4 = await api('PATCH', `/api/animatics/${anim.id}`, { radioPlayId: rpOwn.id }, T.owner);
check(an4.status === 200 && an4.json?.data?.radioPlayId === rpOwn.id, `animatic radio play can be set (${an4.status})`);
const rpDel = await api('DELETE', `/api/radio-plays/${rpOwn.id}`, null, T.owner);
const animAfter = (await api('GET', `/api/animatics/${anim.id}`, null, T.owner)).json?.data;
check(rpDel.status === 200 && animAfter?.radioPlayId === null, `linked radio play deletes and unlinks the animatic (${rpDel.status})`);

// ComfyUI saved workflows are per workspace: members only.
const cw1 = await api('GET', `/api/comfyui/workflows?workspaceId=${ws.id}`, null, T.outsider);
check(cw1.status === 403, `outsider can't list our ComfyUI workflows (${cw1.status})`);
const cw2 = await api('POST', '/api/comfyui/workflows', { workspaceId: ws.id, name: 'evil', workflow: {} }, T.outsider);
check(cw2.status === 403, `outsider can't save a ComfyUI workflow into our workspace (${cw2.status})`);
const cw3 = await api('GET', '/api/comfyui/workflows', null, T.outsider);
check(cw3.status === 400, `ComfyUI workflows without workspaceId -> 400 (${cw3.status})`);
check((await api('GET', `/api/comfyui/workflows?workspaceId=${ws.id}`, null, T.owner)).status === 200, 'owner lists own ComfyUI workflows');

// Batch export: a custom preset must belong to the project's workspace.
const opreset = (await api('POST', `/api/workspaces/${ows.id}/export-presets`, { name: 'Outsider preset', format: 'json', resolution: { width: 1920, height: 1080, label: '1080p' }, settings: {} }, T.outsider)).json?.data;
check(!!opreset?.id, 'outsider created a preset in their own workspace');
const bx = await api('POST', `/api/projects/${P}/batch-export`, { presetId: opreset?.id, sceneIds: [] }, T.owner);
check(bx.status === 404, `batch export with another workspace's preset refused (${bx.status})`);
const bxOk = await api('POST', `/api/projects/${P}/batch-export`, { presetId: 'builtin-youtube', sceneIds: [] }, T.owner);
check(bxOk.status === 200, `batch export with a built-in preset works (${bxOk.status})`);

// Asset versions: only this server's /uploads (or the asset's own host), never fetched.
const take = (await api('POST', `/api/shots/${shot.id}/takes`, { url: ownUpload }, T.owner)).json?.data;
const assetId = take?.assetId;
check(!!assetId, 'take created an asset from our upload');
for (const bad of ['https://evil.example/x.png', 'http://169.254.169.254/latest', '/uploads/../.env', 'file:///etc/passwd', 'data:image/png;base64,AAAA']) {
  const r = await api('POST', `/api/assets/${assetId}/versions`, { url: bad, width: 1, height: 1 }, T.owner);
  check(r.status === 400, `asset version refuses ${bad} (${r.status})`);
}
const avBadThumb = await api('POST', `/api/assets/${assetId}/versions`, { url: ownUpload, thumbnailUrl: 'https://evil.example/t.png', width: 1, height: 1 }, T.owner);
check(avBadThumb.status === 400, `asset version refuses a foreign thumbnailUrl (${avBadThumb.status})`);
const avOk = await api('POST', `/api/assets/${assetId}/versions`, { url: ownUpload, width: 1, height: 1 }, T.owner);
check(avOk.status === 201, `asset version with our own upload url works (${avOk.status})`);
const avOut = await api('POST', `/api/assets/${assetId}/versions`, { url: ownUpload, width: 1, height: 1 }, T.outsider);
check(avOut.status === 403, `outsider can't add asset versions (${avOut.status})`);

// --- Comment events: only members of the comment's project hear about it.
// The viewer is a member of project P but not of P2 (same workspace); the outsider of neither.
const P2 = (await api('POST', `/api/workspaces/${ws.id}/projects`, { name: 'Security E2E (private)' }, T.owner)).json.data;
const story2 = (await api('POST', `/api/projects/${P2.id}/stories`, { name: 'S2' }, T.owner)).json.data;
const scene2 = (await api('POST', `/api/stories/${story2.id}/scenes`, { name: 'Sc2' }, T.owner)).json.data;
function listen(token, workspaceId) {
  const frames = [];
  const s = new WebSocket(`${WS}/ws/events?token=${token}&workspaceId=${workspaceId}`);
  s.on('message', (d) => { try { frames.push(JSON.parse(d.toString())); } catch {} });
  s.on('error', () => {});
  return { frames, close: () => s.close(), opened: new Promise((r) => { s.on('open', r); s.on('close', r); }) };
}
const ears = { owner: listen(T.owner, ws.id), viewer: listen(T.viewer, ws.id), outsider: listen(T.outsider, ws.id), outsiderOwn: listen(T.outsider, ows.id) };
await Promise.all(Object.values(ears).map((e) => e.opened));
await sleep(300); // subscriptions are confirmed asynchronously
const pub = (await api('POST', '/api/comments', { targetType: 'scene', targetId: scene.id, content: 'public pin', pinX: 1, pinY: 2 }, T.owner)).json.data;
const priv = (await api('POST', '/api/comments', { targetType: 'scene', targetId: scene2.id, content: 'private pin', pinX: 3, pinY: 4 }, T.owner)).json.data;
const commentFrames = (e, id) => e.frames.filter((f) => String(f.type).startsWith('comment:') && (f.payload?.comment?.id === id || f.payload?.id === id));
await until(() => commentFrames(ears.owner, priv.id).length > 0 && commentFrames(ears.viewer, pub.id).length > 0, 3000);
check(commentFrames(ears.owner, pub.id).some((f) => f.type === 'comment:created' && f.payload.comment.pinX === 1 && f.payload.projectId === P), 'comment events: owner gets comment:created with the pin');
check(commentFrames(ears.owner, priv.id).length === 1, 'comment events: owner gets the other project\'s comment');
check(commentFrames(ears.viewer, pub.id).length === 1, 'comment events: project viewer gets the event');
await api('PATCH', `/api/comments/${priv.id}`, { content: 'private pin (edited)' }, T.owner);
await api('POST', `/api/comments/${priv.id}/resolve`, null, T.owner);
await api('POST', `/api/comments/${pub.id}/resolve`, null, T.viewer);
await api('DELETE', `/api/comments/${priv.id}`, null, T.owner);
await until(() => commentFrames(ears.owner, priv.id).some((f) => f.type === 'comment:deleted') && commentFrames(ears.viewer, pub.id).some((f) => f.type === 'comment:resolved'), 3000);
check(['comment:created', 'comment:updated', 'comment:resolved', 'comment:deleted'].every((t) => commentFrames(ears.owner, priv.id).some((f) => f.type === t)), 'comment events: created/updated/resolved/deleted all sent');
check(commentFrames(ears.viewer, pub.id).some((f) => f.type === 'comment:resolved' && f.payload.comment.resolved === true), 'comment events: resolve reaches project members');
await sleep(300);
check(commentFrames(ears.viewer, priv.id).length === 0, 'comment events: workspace member outside the project hears nothing');
check(!ears.viewer.frames.some((f) => JSON.stringify(f).includes('private pin')), 'comment events: no private comment text reaches a non-member');
check(!ears.outsider.frames.some((f) => String(f.type).startsWith('comment:')), 'comment events: outsider (refused subscription) hears nothing');
check(!ears.outsiderOwn.frames.some((f) => String(f.type).startsWith('comment:')), 'comment events: outsider in their own workspace hears nothing');
check(!JSON.stringify(ears.owner.frames.filter((f) => String(f.type).startsWith('comment:'))).includes('@spark.test'), 'comment events: no e-mail addresses in the payload');
Object.values(ears).forEach((e) => e.close());

// --- Light script list keeps the same access rules and carries no text.
await matrix('GET scripts summary', 'GET', `/api/projects/${P}/scripts?fields=summary`);
const summary = (await api('GET', `/api/projects/${P}/scripts?fields=summary`, null, T.owner)).json?.data ?? [];
check(summary.length > 0 && summary.every((r) => !('content' in r) && !('screenplayJson' in r) && !('yjsBinary' in r) && typeof r.contentSize === 'number'), 'scripts summary has sizes but no content');
check(((await api('GET', `/api/projects/${P}/scripts`, null, T.owner)).json?.data ?? []).every((r) => 'content' in r), 'default scripts list still has content');

// --- Persisted jobs: only the caller's own jobs, only for project members; no provider ids.
// Rows are inserted directly (finished ones: nothing is ever sent to a provider).
await matrix('GET project jobs', 'GET', `/api/projects/${P}/jobs`);
let pgClient = null;
// Direct rows need a PostgreSQL TEST database (TEST_DATABASE_URL, named flimmer_test…, the one the
// test server was started with). The server's own .env is never read, and with the embedded
// database in memory (the default) there is no way in from here: the part is skipped and said.
try {
  const url = process.env.TEST_DATABASE_URL ?? '';
  const name = /^postgres(ql)?:\/\/[^/]*\/([^?#]*)/.exec(url)?.[2] ?? '';
  if (!name.startsWith('flimmer_test') || name !== TEST_SERVER.database) throw Object.assign(new Error('no test database'), { code: `the test server's database is ${TEST_SERVER.database}` });
  const { default: pg } = await import(`${VP}/server/node_modules/pg/lib/index.js`);
  pgClient = new pg.Client({ connectionString: url });
  await pgClient.connect();
} catch (err) {
  pgClient = null;
  console.log(`SKIP  job rows (no database access: ${err.code ?? err.name})`);
}
if (pgClient) {
  const { randomUUID } = await import('node:crypto');
  const worldJob = randomUUID();
  const upJob = `upscale-e2e-${randomUUID()}`;
  try {
    await pgClient.query(
      `insert into async_jobs (id, kind, workspace_id, project_id, user_id, status, provider, provider_request_id, result_url, metadata, completed_at)
       values ($1, 'world3d', $3, $4, $5, 'failed', 'local', null, null, '{}'::jsonb, now()),
              ($2, 'upscale', $3, $4, $5, 'completed', 'fal', 'e2e-secret-request-id', '/uploads/generated/e2e-not-a-file.png', '{"width":8,"height":4,"nodeId":"n1"}'::jsonb, now())`,
      [worldJob, upJob, ws.id, P, owner.user.id]);
    const mine = await api('GET', `/api/projects/${P}/jobs?recent=600`, null, T.owner);
    const ids = (mine.json?.data ?? []).map((j) => j.id);
    check(mine.status === 200 && ids.includes(worldJob) && ids.includes(upJob), `jobs: owner sees their own jobs (${mine.status})`);
    check(!JSON.stringify(mine.json).includes('e2e-secret-request-id') && !/api[_-]?key/i.test(JSON.stringify(mine.json)), 'jobs: no provider request id or key in the response');
    const running = await api('GET', `/api/projects/${P}/jobs`, null, T.owner);
    check(!(running.json?.data ?? []).some((j) => j.id === worldJob || j.id === upJob), 'jobs: finished jobs are not listed as running');
    const theirs = await api('GET', `/api/projects/${P}/jobs?recent=600`, null, T.viewer);
    check(theirs.status === 200 && !(theirs.json?.data ?? []).some((j) => j.id === worldJob || j.id === upJob), 'jobs: another project member does not see them');
    const other = await api('GET', `/api/projects/${P2.id}/jobs?recent=600`, null, T.owner);
    check(other.status === 200 && !(other.json?.data ?? []).some((j) => j.id === upJob), 'jobs: not listed under another project');
    const up = await api('GET', `/api/ai/upscale/${upJob}/status`, null, T.owner);
    check(up.status === 200 && up.json.data.status === 'completed' && up.json.data.result?.url === '/uploads/generated/e2e-not-a-file.png' && up.json.data.result.width === 8, `upscale status served from the database (${up.status})`);
    check((await api('GET', `/api/ai/upscale/${upJob}/status`, null, T.outsider)).status === 404, 'upscale status: outsider -> 404');
    check((await api('GET', `/api/ai/upscale/${worldJob}/status`, null, T.owner)).status === 404, 'upscale status: a world3d job id -> 404');
    const w3 = await api('GET', `/api/world3d/status/${worldJob}`, null, T.owner);
    check(w3.status === 200 && w3.json.data.status === 'failed', `world3d status served from the database (${w3.status})`);
    check((await api('GET', `/api/world3d/status/${worldJob}`, null, T.outsider)).status === 404, 'world3d status: outsider -> 404');
  } finally {
    await pgClient.query('delete from async_jobs where id = any($1)', [[worldJob, upJob]]).catch(() => {});
    await pgClient.end().catch(() => {});
  }
}

// Unknown routes are refused, public routes stay public.
check((await api('GET', '/api/definitely-not-a-route', null, T.owner)).status === 404, 'unknown route -> 404');
check((await api('GET', '/api/workspaces', null, null)).status === 401, 'no token -> 401');
check((await fetch(API + '/health')).status === 200, '/health public');

console.log(`\n${failures === 0 ? 'ALL PASSED' : failures + ' FAILED'}`);
process.exit(failures ? 1 : 0);
