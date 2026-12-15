// edge-cdp view — relay between a viewer page (preview window / any
// browser) and one host-Edge tab over CDP. Frames go out as SSE, input
// comes back as POSTs. The relay connects to CDP itself (no Origin header),
// so Edge's --remote-allow-origins list is not involved.
// Every request needs the per-run token: any other page in the same
// browser could otherwise drive the corporate session via 127.0.0.1.
import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';
import { randomBytes } from 'node:crypto';

const CDP = process.env.EDGE_CDP_BASE ?? 'http://127.0.0.1:9222';
const MATCH = (process.argv[2] ?? '').toLowerCase();
const TOKEN = randomBytes(16).toString('hex');
const PAGE = readFileSync(new URL('./index.html', import.meta.url));
const IDLE_EXIT_MS = 15000;

const tabs = await (await fetch(CDP + '/json/list')).json();
const tab = tabs.find(t => t.type === 'page' &&
  (!MATCH || t.url.toLowerCase().includes(MATCH) || t.title.toLowerCase().includes(MATCH)));
if (!tab) { console.error(`edge-cdp view: no tab matching '${MATCH}'`); process.exit(1); }

// --- CDP session to the tab ------------------------------------------------
const cdp = new WebSocket(tab.webSocketDebuggerUrl);
let nextId = 1;
const pending = new Map();
const send = (method, params = {}) => new Promise((resolve, reject) => {
  const id = nextId++;
  pending.set(id, { resolve, reject });
  cdp.send(JSON.stringify({ id, method, params }));
});
await new Promise((res, rej) => { cdp.onopen = res; cdp.onerror = () => rej(new Error('cdp websocket error')); });
cdp.onclose = () => { console.error('edge-cdp view: tab closed'); process.exit(0); };

const clients = new Set();
const broadcast = (event, data) => {
  const msg = `event: ${event}\ndata: ${JSON.stringify(data)}\n\n`;
  for (const res of clients) res.write(msg);
};

cdp.onmessage = ev => {
  const m = JSON.parse(ev.data);
  if (m.id && pending.has(m.id)) {
    const p = pending.get(m.id); pending.delete(m.id);
    return m.error ? p.reject(new Error(m.error.message)) : p.resolve(m.result);
  }
  if (m.method === 'Page.screencastFrame') {
    send('Page.screencastFrameAck', { sessionId: m.params.sessionId }).catch(() => {});
    broadcast('frame', m.params.data);
  } else if (m.method === 'Page.frameNavigated' && !m.params.frame.parentId) {
    broadcast('url', m.params.frame.url);
  }
};

await send('Page.enable');

let size = null;
const startCast = async (w, h) => {
  size = { w, h };
  // Render the tab at the viewer's size so frames map 1:1 to the canvas.
  await send('Emulation.setDeviceMetricsOverride',
    { width: w, height: h, deviceScaleFactor: 1, mobile: false });
  await send('Page.stopScreencast').catch(() => {});
  await send('Page.startScreencast', { format: 'jpeg', quality: 80, maxWidth: w, maxHeight: h });
};
// Screencast stays silent while the Edge window is minimised/occluded on
// Windows; captureScreenshot still renders. Snap after input + slow poll.
let snapping = false;
const snap = async () => {
  if (snapping || !size || clients.size === 0) return;
  snapping = true;
  try {
    const { data } = await send('Page.captureScreenshot', { format: 'jpeg', quality: 80 });
    broadcast('frame', data);
  } catch {} finally { snapping = false; }
};
let snapTimers = [];
const snapSoon = () => {
  snapTimers.forEach(clearTimeout);
  snapTimers = [150, 700, 2000].map(ms => setTimeout(snap, ms));
};
setInterval(snap, 1500);

const stopCast = async () => {
  await send('Page.stopScreencast').catch(() => {});
  await send('Emulation.clearDeviceMetricsOverride').catch(() => {});
};

// --- input -------------------------------------------------------------------
const actions = {
  mouse: p => send('Input.dispatchMouseEvent', p),
  key: p => send('Input.dispatchKeyEvent', p),
  insert: ({ text }) => send('Input.insertText', { text }),
  navigate: ({ url }) => send('Page.navigate',
    { url: /^[a-z][a-z0-9+.-]*:/i.test(url) ? url : `https://${url}` }),
  history: async ({ delta }) => {
    const h = await send('Page.getNavigationHistory');
    const e = h.entries[h.currentIndex + delta];
    if (e) await send('Page.navigateToHistoryEntry', { entryId: e.id });
  },
  reload: () => send('Page.reload'),
  resize: ({ w, h }) => startCast(w, h),
  // Screencast only emits on change; a resize forces a fresh frame.
  refresh: () => size && startCast(size.w, size.h),
};

// --- HTTP ----------------------------------------------------------------------
let idleTimer = null;
const armIdleExit = () => {
  clearTimeout(idleTimer);
  if (clients.size === 0) idleTimer = setTimeout(async () => { await stopCast(); process.exit(0); }, IDLE_EXIT_MS);
};

const server = createServer(async (req, res) => {
  const port = server.address().port;
  if (![`127.0.0.1:${port}`, `localhost:${port}`].includes(req.headers.host)) {
    res.writeHead(403).end(); return;
  }
  const url = new URL(req.url, `http://${req.headers.host}`);
  if (url.searchParams.get('t') !== TOKEN) { res.writeHead(403).end('bad token'); return; }

  if (req.method === 'GET' && url.pathname === '/') {
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' });
    res.end(PAGE); return;
  }
  if (req.method === 'GET' && url.pathname === '/events') {
    res.writeHead(200, { 'content-type': 'text/event-stream', 'cache-control': 'no-store', connection: 'keep-alive' });
    clients.add(res); armIdleExit();
    res.write(`event: url\ndata: ${JSON.stringify(tab.url)}\n\n`);
    req.on('close', () => { clients.delete(res); armIdleExit(); });
    return;
  }
  if (req.method === 'POST' && url.pathname === '/input') {
    let body = '';
    for await (const c of req) body += c;
    try {
      const { action, ...p } = JSON.parse(body);
      if (!actions[action]) throw new Error(`unknown action ${action}`);
      await actions[action](p);
      if (action !== 'mouse' || p.type !== 'mouseMoved') snapSoon();
      res.writeHead(204).end();
    } catch (e) {
      res.writeHead(500, { 'content-type': 'text/plain' }).end(e.message);
    }
    return;
  }
  res.writeHead(404).end();
});

server.listen(0, '127.0.0.1', () => {
  console.log(`http://127.0.0.1:${server.address().port}/?t=${TOKEN}`);
  armIdleExit();
});
