// hostpocket.mjs: use a computer the owner invited you to, from a terminal or
// as an MCP server. Built into one file by agent/build.sh.
//
//   node hostpocket.mjs '<link>' guide
//   node hostpocket.mjs '<link>' run 'git status' --cwd '~/code/app'
//   node hostpocket.mjs '<link>' mcp
//
// The link can also come from the HOSTPOCKET_LINK environment variable.
import { readFileSync, writeFileSync } from 'node:fs';
import { createInterface } from 'node:readline';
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
  console.log(`${GUIDE}\n\nCommands here\n${TOOLS.map((t) => `  ${t.name.padEnd(11)}${t.text}`).join('\n')}\n\nrun waits until the command is over (--up-to <seconds> to stop waiting earlier).\nscreenshot and act save a picture: --out shot.jpg. act takes steps as JSON.\nmcp starts an MCP server on standard input and output.`);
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

async function once() {
  const { o, plain } = options(rest);
  const c = await open().catch((e) => fail(e.message));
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
else {
  if (!link) fail("Give the owner's link first, or set HOSTPOCKET_LINK. Example:\n  node hostpocket.mjs 'https://hostpocket-app.vercel.app/agent/#…' status");
  try { parseLink(link); } catch (e) { fail(e.message); }
  if (typeof WebSocket === 'undefined') fail('This needs Node 22 or newer.');
  await (tool === 'mcp' ? mcp() : once());
}
