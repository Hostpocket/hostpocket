#!/usr/bin/env node
/*
 * decrypt-child.cjs — runs UNDER Termius's own Electron runtime
 * (ELECTRON_RUN_AS_NODE=1 /Applications/Termius.app/Contents/MacOS/Termius)
 * so it can load Termius's native keytar + libtermius crypto modules. We never
 * reimplement the cipher: we hand the encrypted blobs to Termius's own code.
 *
 * Reads an encrypted IndexedDB dump (JSON), finds the base64 localKey, and
 * recursively decrypts every encrypted-looking string in place. Writes the
 * decrypted JSON to --out (mode 600) and prints a one-line JSON summary.
 *
 * No third-party deps; only Termius's shipped modules + Node stdlib.
 */
'use strict';
const fs = require('fs');

function parseArgs(argv) {
  const o = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--input') o.input = argv[++i];
    else if (a === '--out') o.out = argv[++i];
    else if (a === '--keytar') o.keytar = argv[++i];
    else if (a === '--libtermius') o.libtermius = argv[++i];
  }
  for (const k of ['input', 'out', 'keytar', 'libtermius']) {
    if (!o[k]) throw new Error(`missing --${k}`);
  }
  return o;
}

const looksLikeKey = (v) => typeof v === 'string' && /^[A-Za-z0-9+/=]{32,}$/.test(v);
const looksEncrypted = (v) =>
  typeof v === 'string' && v.length >= 24 && v.length % 4 === 0 && /^[A-Za-z0-9+/]+={0,2}$/.test(v);
function looksTextual(s) {
  if (!s.length) return true;
  let p = 0;
  for (const ch of s) {
    const c = ch.codePointAt(0);
    if (c === 9 || c === 10 || c === 13 || (c >= 32 && c !== 127)) p++;
  }
  return p / s.length > 0.9;
}

async function findLocalKey(opts, dump) {
  if (process.env.TERMIUS_LOCAL_KEY) return { key: process.env.TERMIUS_LOCAL_KEY.trim(), src: 'env' };
  // 1) Termius keychain, via Termius's own keytar
  try {
    const keytar = require(opts.keytar);
    const services = ['Termius', 'Termius (MAS)', 'termius', 'com.termius-dmg.mac', 'Termius Safe Storage'];
    const accounts = ['localKey', 'Termius Key'];
    for (const s of services) {
      for (const a of accounts) {
        try {
          const v = await keytar.getPassword(s, a);
          if (looksLikeKey(v)) return { key: v, src: `keychain:${s}/${a}` };
        } catch { /* try next */ }
      }
    }
  } catch { /* keytar unavailable */ }
  // 2) a localKey field embedded in the dump
  let found = null;
  (function walk(v, k) {
    if (found) return;
    if (typeof v === 'string' && k === 'localKey' && looksLikeKey(v)) { found = v; return; }
    if (v && typeof v === 'object') for (const [kk, vv] of Object.entries(v)) walk(vv, kk);
  })(dump, '');
  if (found) return { key: found, src: 'indexeddb' };
  throw new Error('localKey not found (keychain + dump). Grant keychain access or set TERMIUS_LOCAL_KEY.');
}

function makeDecryptor(opts, b64key) {
  const { crypto } = require(opts.libtermius);
  crypto.init();
  const sys = crypto.systems.FromEncryptionKey(Buffer.from(b64key, 'base64'));
  return (b64) => {
    const d = sys.decrypt(Buffer.from(b64, 'base64'));
    return d ? d.toString() : null;
  };
}

let decCount = 0;
function deepDecrypt(v, dec) {
  if (typeof v === 'string') {
    if (!looksEncrypted(v)) return v;
    try {
      const d = dec(v);
      if (d != null && looksTextual(d)) { decCount++; return d; }
    } catch { /* leave as-is */ }
    return v;
  }
  if (Array.isArray(v)) return v.map((x) => deepDecrypt(x, dec));
  if (v && typeof v === 'object') {
    const o = {};
    for (const [k, x] of Object.entries(v)) o[k] = deepDecrypt(x, dec);
    return o;
  }
  return v;
}

(async () => {
  const opts = parseArgs(process.argv.slice(2));
  const dump = JSON.parse(fs.readFileSync(opts.input, 'utf8'));
  const { key, src } = await findLocalKey(opts, dump);
  const dec = makeDecryptor(opts, key);
  const out = deepDecrypt(dump, dec);
  fs.writeFileSync(opts.out, JSON.stringify(out, null, 2), { mode: 0o600 });
  process.stdout.write(JSON.stringify({ ok: true, localKeySource: src, fieldsDecrypted: decCount }) + '\n');
})().catch((e) => { console.error(e.message || String(e)); process.exit(1); });
