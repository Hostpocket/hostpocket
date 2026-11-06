#!/usr/bin/env node
/*
 * extract.mjs — Termius -> Tether one-time migrator (macOS).
 *
 * Stage A (this process, system Node 22+): launch Termius with a local-only
 *   Chrome DevTools port and dump every IndexedDB object store through Termius's
 *   own browser context (values still encrypted).
 * Stage B: re-run Termius as Node (ELECTRON_RUN_AS_NODE) via decrypt-child.cjs
 *   to decrypt the blobs with Termius's own crypto + keychain localKey.
 *
 * Output (dir mode 700, files 600): encrypted-indexeddb.json, decrypted.json,
 * plus a redacted schema summary on stdout. Formatting to sshconfig/keys is a
 * second step once we've confirmed the decrypted shape.
 *
 * Usage: node extract.mjs --out ./out [--port 9222]
 * No third-party npm deps.
 */
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { setTimeout as sleep } from 'node:timers/promises';

// Locate the installed Termius desktop app per-OS. Override with env vars
// TERMIUS_EXECUTABLE + TERMIUS_RESOURCES if your install lives elsewhere.
const firstExisting = (cands) => {
  for (const p of cands) { try { if (p && fs.existsSync(p)) return p; } catch { /* ignore */ } }
  return null;
};
function resolveTermius() {
  const home = os.homedir();
  let executable = process.env.TERMIUS_EXECUTABLE || null;
  let resources = process.env.TERMIUS_RESOURCES || null;
  if (!executable || !resources) {
    if (process.platform === 'darwin') {
      const app = firstExisting(['/Applications/Termius.app', path.join(home, 'Applications/Termius.app')]);
      if (app) { executable ||= path.join(app, 'Contents/MacOS/Termius'); resources ||= path.join(app, 'Contents/Resources'); }
    } else if (process.platform === 'linux') {
      // Covers .deb/.rpm (/opt, /usr), snap (/snap/termius-app/current), and
      // AppImage (binary anywhere — rely on TERMIUS_EXECUTABLE for those).
      executable ||= firstExisting(['/opt/Termius/termius', '/opt/Termius/Termius', '/usr/bin/termius',
        '/usr/lib/termius/termius', path.join(home, '.local/share/Termius/termius'),
        '/snap/bin/termius-app', '/snap/termius-app/current/termius-app', '/snap/termius-app/current/Termius']);
      resources ||= firstExisting(['/opt/Termius/resources', '/usr/lib/termius/resources',
        '/snap/termius-app/current/resources',
        executable && path.join(path.dirname(executable), 'resources')]);
    } else if (process.platform === 'win32') {
      const la = process.env.LOCALAPPDATA || path.join(home, 'AppData/Local');
      executable ||= firstExisting([path.join(la, 'Programs/Termius/Termius.exe'), 'C:/Program Files/Termius/Termius.exe']);
      resources ||= executable && firstExisting([path.join(path.dirname(executable), 'resources')]);
    }
  }
  if (!executable || !resources) {
    throw new Error(
      'Could not locate Termius automatically (snap/flatpak/AppImage installs vary). Find it with:\n' +
      '  snap list | grep -i termius ; flatpak list | grep -i termius\n' +
      '  find / -type d -iname app.asar.unpacked -path "*ermius*" 2>/dev/null\n' +
      'then set TERMIUS_EXECUTABLE (the binary) and TERMIUS_RESOURCES (the dir containing app.asar.unpacked).');
  }
  const unpacked = path.join(resources, 'app.asar.unpacked', 'node_modules');
  return { executable, keytar: path.join(unpacked, '@termius', 'keytar'), libtermius: path.join(unpacked, '@termius', 'libtermius') };
}
const TERMIUS = resolveTermius();
const EXE = TERMIUS.executable;
const KEYTAR = TERMIUS.keytar;
const LIBTERMIUS = TERMIUS.libtermius;

function arg(name, def) {
  const i = process.argv.indexOf(name);
  if (i < 0) return def;
  const v = process.argv[i + 1];
  return v && !v.startsWith('--') ? v : true;
}
const OUT = path.resolve(arg('--out', 'termius-export'));
const PORT = Number(arg('--port', 9222));

const reachable = async () => {
  try { return (await fetch(`http://127.0.0.1:${PORT}/json/version`)).ok; } catch { return false; }
};

async function ensureTermius() {
  if (await reachable()) return null;
  const c = spawn(EXE, [`--remote-debugging-port=${PORT}`, '--remote-debugging-address=127.0.0.1'],
    { detached: true, stdio: 'ignore' });
  c.unref();
  const deadline = Date.now() + 30000;
  while (Date.now() < deadline) { if (await reachable()) return c; await sleep(500); }
  throw new Error(`Termius DevTools did not come up on :${PORT}. Quit Termius fully and retry.`);
}

async function pickTarget() {
  const ts = await (await fetch(`http://127.0.0.1:${PORT}/json/list`)).json();
  const pages = ts.filter((t) => t.type === 'page' && t.webSocketDebuggerUrl);
  return pages.find((p) => p.url?.startsWith('file://') && p.url.includes('ui-process'))
      || pages.find((p) => p.url?.startsWith('file://')) || pages[0];
}

function cdp(url) {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url);
    let id = 0; const pend = new Map();
    ws.addEventListener('open', () => resolve({
      call(method, params = {}) {
        const i = ++id; ws.send(JSON.stringify({ id: i, method, params }));
        return new Promise((res, rej) => pend.set(i, { res, rej }));
      },
      close() { try { ws.close(); } catch {} },
    }));
    ws.addEventListener('error', () => reject(new Error('CDP websocket error')));
    ws.addEventListener('message', (ev) => {
      const m = JSON.parse(ev.data);
      if (m.id && pend.has(m.id)) { const p = pend.get(m.id); pend.delete(m.id); m.error ? p.rej(new Error(m.error.message)) : p.res(m.result); }
    });
  });
}

// Serialized into Termius's page: dump every IndexedDB db + object store.
function browserDump() {
  const toP = (r) => new Promise((res, rej) => { r.onsuccess = () => res(r.result); r.onerror = () => rej(r.error); });
  return (async () => {
    const dbs = indexedDB.databases ? await indexedDB.databases() : [];
    const out = [];
    for (const info of dbs) {
      if (!info?.name) continue;
      const db = await toP(indexedDB.open(info.name));
      const stores = {};
      for (const s of Array.from(db.objectStoreNames)) {
        try { stores[s] = await toP(db.transaction(s, 'readonly').objectStore(s).getAll()); }
        catch (e) { stores[s] = { __error: String(e) }; }
      }
      out.push({ name: db.name, version: db.version, stores });
      db.close();
    }
    return JSON.stringify({ databases: out });
  })();
}

async function dumpIndexedDB() {
  const t = await pickTarget();
  if (!t) throw new Error('No debuggable Termius page target found.');
  const client = await cdp(t.webSocketDebuggerUrl);
  try {
    const r = await client.call('Runtime.evaluate',
      { expression: `(${browserDump.toString()})()`, awaitPromise: true, returnByValue: true, timeout: 60000 });
    if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text);
    return r.result.value;
  } finally { client.close(); }
}

function decryptDump(encPath, outPath) {
  const child = path.join(import.meta.dirname, 'decrypt-child.cjs');
  return new Promise((res, rej) => {
    const c = spawn(EXE, [child, '--input', encPath, '--out', outPath, '--keytar', KEYTAR, '--libtermius', LIBTERMIUS],
      { env: { ...process.env, ELECTRON_RUN_AS_NODE: '1' }, stdio: ['ignore', 'pipe', 'pipe'] });
    let so = '', se = '';
    c.stdout.on('data', (d) => (so += d));
    c.stderr.on('data', (d) => (se += d));
    c.on('close', (code) => (code === 0 ? res(JSON.parse(so.trim() || '{}')) : rej(new Error(se.trim() || `decrypt exited ${code}`))));
  });
}

// Redacted peek so we can learn the schema without printing secrets.
function summarize(decrypted) {
  const redact = (v) => typeof v === 'string' ? (v.length > 24 ? `<str:${v.length}>` : v) : v;
  for (const db of decrypted.databases || []) {
    console.log(`db: ${db.name} (v${db.version})`);
    for (const [store, rows] of Object.entries(db.stores)) {
      const n = Array.isArray(rows) ? rows.length : 0;
      console.log(`  store ${store}: ${n} rows`);
      if (n > 0) {
        const sample = {};
        for (const [k, v] of Object.entries(rows[0])) sample[k] = Array.isArray(v) ? `[${v.length}]` : redact(v);
        console.log(`    sample: ${JSON.stringify(sample)}`);
      }
    }
  }
}

(async () => {
  fs.mkdirSync(OUT, { recursive: true, mode: 0o700 });
  fs.chmodSync(OUT, 0o700);
  const launched = await ensureTermius();
  try {
    const encPath = path.join(OUT, 'encrypted-indexeddb.json');
    const decPath = path.join(OUT, 'decrypted.json');
    const json = await dumpIndexedDB();
    fs.writeFileSync(encPath, json, { mode: 0o600 });
    const summary = await decryptDump(encPath, decPath);
    console.error(`decrypt: ${JSON.stringify(summary)}`);
    summarize(JSON.parse(fs.readFileSync(decPath, 'utf8')));
    console.error(`\nWrote ${decPath}`);
  } finally {
    if (launched) try { launched.kill(); } catch {}
  }
})().catch((e) => { console.error('ERROR:', e.message || String(e)); process.exit(1); });
