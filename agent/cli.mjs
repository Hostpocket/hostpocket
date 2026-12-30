// hostpocket.mjs: use a computer the owner invited you to, from a terminal or
// as an MCP server. Built into one file by agent/build.sh.
//
//   node hostpocket.mjs '<link>' guide
//   node hostpocket.mjs '<link>' run 'git status' --cwd '~/code/app'
//   node hostpocket.mjs '<link>' mcp
//
// The link can also come from the HOSTPOCKET_LINK environment variable.
import { readFileSync, writeFileSync, mkdirSync, rmSync, chmodSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { createHash } from 'node:crypto';
import { createConnection, createServer } from 'node:net';
import { spawn } from 'node:child_process';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { RTCPeerConnection } from 'werift';
import { connect, GUIDE, parseLink, TOOLS } from '../app/web/agent/client.js';

const argv = process.argv.slice(2);
const link = argv[0]?.includes('#') ? argv.shift() : process.env.HOSTPOCKET_LINK;
const [tool = 'help', ...rest] = argv;

/** werift speaks WebRTC in plain JavaScript; adapt the few names that differ. */
class RTC extends RTCPeerConnection {
  // HOSTPOCKET_TUNNEL=1: don't try a direct connection first.
  constructor(c) { super({ iceServers: c.iceServers.slice(0, 1), ...(process.env.HOSTPOCKET_TUNNEL ? { iceTransportPolicy: 'relay' } : {}) }); }
  set onconnectionstatechange(f) { this.connectionStateChange.subscribe(f); }
  set onicecandidate(f) { this.onIceCandidate.subscribe((c) => f({ candidate: c && { candidate: c.candidate, sdpMid: c.sdpMid, sdpMLineIndex: c.sdpMLineIndex } })); }
  createDataChannel(label, o) {
    const d = super.createDataChannel(label, o), on = {};
    return {
      send: (x) => d.send(x),
      set onmessage(f) { d.onMessage.subscribe((data) => f({ data: typeof data === 'string' ? data : data.toString('utf8') })); },
      set onopen(f) { d.stateChanged.subscribe((s) => s === 'open' && f()); },
      set onclose(f) { on.close = f; d.stateChanged.subscribe((s) => s === 'closed' && f()); },
    };
  }
}
const open = () => connect(link, { RTC, WS: globalThis.WebSocket, say: (t) => process.stderr.write(`${t}…\n`) });

const help = () => {
  console.log(`${GUIDE}\n\nCommands here\n${TOOLS.map((t) => `  ${t.name.padEnd(11)}${t.text}`).join('\n')}\n\nrun waits until the command is over (--up-to <seconds> to stop waiting earlier).\nscreenshot and act save a picture: --out shot.jpg. act takes steps as JSON.\nmcp starts an MCP server on standard input and output.\nThe connection stays open between commands for 15 minutes (HOSTPOCKET_IDLE), so only the first one waits for it. disconnect closes it.`);
};
const fail = (m) => { console.error(m); process.exit(1); };

function options(words) {
  const o = {}, plain = [];
  for (let i = 0; i < words.length; i++) {
    const m = /^--([a-z-]+)(?:=(.*))?$/s.exec(words[i]);
    if (m) o[m[1]] = m[2] ?? words[++i]; else plain.push(words[i]);
  }
  return { o, plain };
}

// --- one connection, kept open -------------------------------------------------
// Connecting takes seconds (more through the server); a command takes
// milliseconds. So the first command starts a small background process that
// holds the connection, and every later command talks to it over a private
// local socket (like ssh's ControlMaster). It quits after HOSTPOCKET_IDLE
// minutes without commands (default 15). HOSTPOCKET_KEEP=0 turns it off.
const key = link ? createHash('sha256').update(link).digest('hex').slice(0, 16) : '';
const uid = process.getuid?.() ?? 'u';
const sockDir = `${tmpdir()}/hostpocket-${uid}`;
const sockPath = process.platform === 'win32' ? `\\\\.\\pipe\\hostpocket-${uid}-${key}` : `${sockDir}/${key}.sock`;

/** Ask the kept-open connection; null when there is none. */
function viaKeeper(req, onEvent) {
  return new Promise((resolve) => {
    const s = createConnection(sockPath);
    let buf = '', settled = false;
    const done = (v) => { if (!settled) { settled = true; resolve(v); s.end(); } };
    s.on('error', () => done(null));
    s.on('connect', () => s.write(`${JSON.stringify(req)}\n`));
    s.on('data', (d) => {
      buf += d;
      let i;
      while ((i = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, i); buf = buf.slice(i + 1);
        let m; try { m = JSON.parse(line); } catch { continue; }
        if (m.event) onEvent?.(m.event); else done(m);
      }
    });
    s.on('close', () => done(settled ? null : { err: 'The kept-open connection closed.' }));
  });
}

async function startKeeper() {
  if (process.platform !== 'win32') { mkdirSync(sockDir, { recursive: true, mode: 0o700 }); chmodSync(sockDir, 0o700); }
  const p = spawn(process.execPath, [fileURLToPath(import.meta.url), 'keeper'], { detached: true, stdio: 'ignore', env: { ...process.env, HOSTPOCKET_LINK: link } });
  p.unref();
  for (let i = 0; i < 50; i++) { // the socket is up long before it connects
    await new Promise((r) => setTimeout(r, 60));
    if (await viaKeeper({ op: 'ping' })) return true;
  }
  return false;
}

async function keeper() {
  let c = null, opening = null, last = Date.now();
  const idle = Number(process.env.HOSTPOCKET_IDLE ?? 15) * 60000;
  const get = async () => {
    if (c) return c;
    opening ??= connect(link, { RTC, WS: globalThis.WebSocket }).then((x) => { c = x; x.closed.then(() => { c = null; }); return x; }).finally(() => { opening = null; });
    return opening;
  };
  get().catch(() => {}); // start connecting now; a failure is retried per command
  if (process.platform !== 'win32') rmSync(sockPath, { force: true });
  const server = createServer((sock) => {
    let buf = '';
    const send = (m) => { try { sock.write(`${JSON.stringify(m)}\n`); } catch {} };
    sock.on('error', () => {});
    sock.on('data', async (d) => {
      buf += d;
      let i;
      while ((i = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, i); buf = buf.slice(i + 1);
        let q; try { q = JSON.parse(line); } catch { continue; }
        last = Date.now();
        if (q.op === 'ping') { send({ ok: true }); continue; }
        if (q.op === 'quit') { send({ ok: true }); setTimeout(() => process.exit(0), 50); continue; }
        try {
          const conn = await get();
          const r = q.op === 'run'
            ? await conn.run(q.command, { cwd: q.cwd, upTo: q.upTo, progress: (st, text) => send({ event: { state: st.state, text } }) })
            : await conn.call(q.name, q.args ?? {});
          send({ ok: r });
        } catch (e) { send({ err: e.message }); }
      }
    });
  });
  server.listen(sockPath, () => { if (process.platform !== 'win32') chmodSync(sockPath, 0o600); });
  setInterval(() => { if (Date.now() - last > idle) process.exit(0); }, 30000).unref?.();
  const bye = () => { if (process.platform !== 'win32') rmSync(sockPath, { force: true }); process.exit(0); };
  process.on('SIGTERM', bye); process.on('SIGINT', bye);
}

/** The same commands, as one connection: kept-open when possible. */
async function session() {
  const keep = process.env.HOSTPOCKET_KEEP !== '0';
  if (keep && (await viaKeeper({ op: 'ping' }) || await startKeeper())) {
    const ask = async (req, ev) => {
      const r = await viaKeeper(req, ev);
      if (!r) throw new Error('Lost the kept-open connection. Try again.');
      if (r.err) throw new Error(r.err);
      return r.ok;
    };
    return {
      call: (name, args) => ask({ op: 'call', name, args }),
      run: (command, { cwd, upTo, progress }) => ask({ op: 'run', command, cwd, upTo }, (e) => progress?.({ state: e.state }, e.text ?? '')),
      close: () => {},
    };
  }
  return open();
}

async function once() {
  const { o, plain } = options(rest);
  const c = await session().catch((e) => fail(e.message));
  let code = 0;
  try {
    if (tool === 'run') {
      const r = await c.run(plain.join(' '), { cwd: o.cwd, upTo: Number(o['up-to'] ?? 7200), progress: (s, text) => { if (s.state === 'waiting for approval') process.stderr.write('Waiting for the owner to allow this…\n'); process.stdout.write(text); } });
      process.stderr.write(`\n[${r.state}${r.exit === undefined ? '' : `, exit ${r.exit}`}, ${r.seconds}s, job ${r.job}]${r.hint ? `\n${r.hint}` : ''}\n`);
      code = r.state === 'done' ? r.exit : 1;
    } else {
      const spec = TOOLS.find((t) => t.name === tool) ?? fail(`There is no command ${tool}. Try guide.`);
      const args = { ...o };
      Object.keys(spec.args).forEach((k, i) => { if (plain[i] !== undefined) args[k] = plain[i]; });
      for (const [k, [type]] of Object.entries(spec.args)) if (typeof args[k] === 'string' && type !== 'string') args[k] = JSON.parse(args[k]);
      if (tool === 'write' && args.text === '-') args.text = readFileSync(0, 'utf8');
      const r = await c.call(tool, args);
      if (r.jpeg) { const f = o.out ?? 'hostpocket-screen.jpg'; writeFileSync(f, Buffer.from(r.jpeg, 'base64')); delete r.jpeg; r.saved = f; }
      console.log(tool === 'read' && r.text !== undefined ? r.text : JSON.stringify(r, null, 2));
    }
  } catch (e) { console.error(e.message); code = 1; }
  c.close();
  process.exit(code);
}

async function mcp() {
  let c = null, opening = null;
  const get = async () => {
    if (c) return c;
    opening ??= open().then((x) => { c = x; x.closed.then(() => { c = null; }); return x; }).finally(() => { opening = null; });
    return opening;
  };
  const write = (m) => process.stdout.write(`${JSON.stringify({ jsonrpc: '2.0', ...m })}\n`);
  const tools = TOOLS.map((t) => ({
    name: t.name, description: t.text,
    inputSchema: { type: 'object', properties: Object.fromEntries(Object.entries(t.args).map(([k, [type, d]]) => [k, { type, description: d, ...(type === 'array' ? { items: { type: 'object' } } : {}) }])), required: Object.entries(t.args).filter(([, v]) => v[2]).map(([k]) => k) },
  }));
  const handle = async ({ id, method, params }) => {
    if (id === undefined) return;
    if (method === 'initialize') return write({ id, result: { protocolVersion: params?.protocolVersion ?? '2025-06-18', capabilities: { tools: {} }, serverInfo: { name: 'hostpocket', version: '1' }, instructions: GUIDE } });
    if (method === 'ping') return write({ id, result: {} });
    if (method === 'tools/list') return write({ id, result: { tools } });
    if (method !== 'tools/call') return write({ id, error: { code: -32601, message: `No method ${method}` } });
    try {
      const { jpeg, ...r } = await (await get()).call(params.name, params.arguments ?? {});
      const content = [{ type: 'text', text: JSON.stringify(r) }];
      if (jpeg) content.push({ type: 'image', data: jpeg, mimeType: 'image/jpeg' });
      write({ id, result: { content } });
    } catch (e) { write({ id, result: { content: [{ type: 'text', text: e.message }], isError: true } }); }
  };
  createInterface({ input: process.stdin }).on('line', (l) => { let m; try { m = JSON.parse(l); } catch { return; } handle(m); }).on('close', () => process.exit(0));
}

if (tool === 'help' || tool === 'guide' || tool === '--help') help();
else if (tool === 'disconnect') { if (link) await viaKeeper({ op: 'quit' }); console.log('Disconnected.'); }
else {
  if (!link) fail("Give the owner's link first, or set HOSTPOCKET_LINK. Example:\n  node hostpocket.mjs 'https://hostpocket-app.vercel.app/agent/#…' status");
  try { parseLink(link); } catch (e) { fail(e.message); }
  if (typeof WebSocket === 'undefined') fail('This needs Node 22 or newer.');
  await (tool === 'mcp' ? mcp() : tool === 'keeper' ? keeper() : once());
}
