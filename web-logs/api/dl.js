// Hostpocket download + link tracker — GET /dl/<file>?src=<source>
// Logs ONE anonymous row, then 302s to the real file on GitHub Releases.
// Privacy: the IP is never stored. The row id is a hash of (secret daily
// salt + IP + user-agent), so the same person downloading twice on one day
// counts once, but nobody can be followed across days or identified.
import crypto from 'node:crypto';
import { createClient } from '@supabase/supabase-js';

const REL = 'https://github.com/ggaryaman12/tether-releases/releases/latest/download/';
const FILES = {
  'macos.zip': ['macos', 'tether-macos.zip'],
  'macos-arm64.tar.xz': ['macos', 'tether-macos-arm64.tar.xz'],
  'macos.dmg': ['macos', 'tether-macos.dmg'],
  'windows.zip': ['windows', 'tether-windows.zip'],
  'windows-setup.exe': ['windows', 'tether-windows-setup.exe'],
  'android.apk': ['android', 'tether-android.apk'],
  'linux.tar.gz': ['linux', 'tether-linux.tar.gz'],
};
// Platforms ship on different versions (Mac is built locally, Windows/Linux/
// Android wait for CI), so "latest release" is wrong for some of them. Send
// each file to the release of ITS platform's current version (versions.json),
// falling back to latest if the manifest can't be read.
// Last-known-good fallback if GitHub's raw CDN is unreachable on a cold start.
// Keep in step with tether-releases/versions.json when releasing.
const FALLBACK = { macos: '0.26.1', windows: '0.26.1', android: '0.26.1', linux: '0.26.1' };
let manifest = null, manifestAt = 0;
async function fileUrl(f) {
  const [plat, asset] = FILES[f];
  if (!manifest || Date.now() - manifestAt > 5 * 60e3) {
    for (let i = 0; i < 2 && (!manifest || Date.now() - manifestAt > 5 * 60e3); i++) {
      try {
        const r = await fetch('https://raw.githubusercontent.com/ggaryaman12/tether-releases/main/versions.json',
          { cache: 'no-store', signal: AbortSignal.timeout(1500) });
        if (r.ok) { manifest = await r.json(); manifestAt = Date.now(); }
      } catch (_) {}
    }
  }
  const v = manifest?.[plat] ?? FALLBACK[plat];
  return v ? `https://github.com/ggaryaman12/tether-releases/releases/download/v${v}/${asset}` : REL + asset;
}
const TARGETS = {
  ...Object.fromEntries(Object.keys(FILES).map((f) => [f, 'file'])),
  // link clicks (not files): bio link, web app, GitHub
  'site': 'https://hostpocket.vercel.app/',
  'webapp': 'https://hostpocket-app.vercel.app/',
  'github': 'https://github.com/ggaryaman12/tether',
};
const BOT = /bot|crawl|spider|slurp|preview|facebookexternalhit|meta-externalagent|whatsapp|telegram|discord|slack|headless|python-requests|go-http|scanner|monitor/i;

function osOf(ua) {
  if (/iphone|ipad/i.test(ua)) return 'ios';
  if (/android/i.test(ua)) return 'android';
  if (/windows/i.test(ua)) return 'windows';
  if (/mac os x|macintosh|darwin/i.test(ua)) return 'mac';
  if (/linux/i.test(ua)) return 'linux';
  if (/curl|wget|powershell/i.test(ua)) return 'terminal';
  return 'other';
}

function sourceOf(q, ref) {
  const s = String(q ?? '').toLowerCase().replace(/[^a-z0-9_-]/g, '').slice(0, 24);
  if (s) return s;
  try {
    const h = new URL(ref).hostname.replace(/^www\./, '');
    if (h.includes('instagram')) return 'instagram';
    if (h.includes('linkedin') || h === 'lnkd.in') return 'linkedin';
    if (h.includes('reddit')) return 'reddit';
    if (h === 't.co' || h.includes('twitter') || h === 'x.com') return 'x';
    if (h.includes('github')) return 'github';
    if (h.includes('tether-topaz') || h === 'hostpocket.vercel.app' || h.startsWith('hostpocket.')) return 'landing';
    if (h.includes('youtube')) return 'youtube';
    return h.slice(0, 24);
  } catch { return 'direct'; }
}

// Installer progress pings (install.sh / install.ps1): /dl/install-<step>.
// Same daily hash as the download, so start → downloaded → ok can be joined
// per person-day to get an install success rate and where it fails.
const INSTALL_STEPS = new Set(['start', 'downloaded', 'ok', 'fail']);

export default async function handler(req, res) {
  const f = String(req.query.f ?? '');
  const step = f.startsWith('install-') ? f.slice(8) : null;
  const target = TARGETS[f];
  if (!target && !(step && INSTALL_STEPS.has(step))) return res.status(404).send('unknown file');

  const ua = String(req.headers['user-agent'] ?? '');
  const ip = String(req.headers['x-forwarded-for'] ?? '').split(',')[0].trim();
  const day = new Date().toISOString().slice(0, 10);
  const h = crypto.createHash('sha256')
    .update(`${process.env.DL_SALT ?? 'hp'}|${day}|${ip}|${ua}`).digest('hex');
  const aid = `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-8${h.slice(17, 20)}-${h.slice(20, 32)}`;

  const isFile = f.includes('.');
  const clip = (v, n = 24) => String(v ?? '').replace(/[^A-Za-z0-9_.-]/g, '').slice(0, n) || null;
  const country = String(req.headers['x-vercel-ip-country'] ?? '').slice(0, 2) || null;
  const row = step ? {
    aid,
    event: 'install',
    platform: clip(req.query.os, 16) ?? osOf(ua),
    app_version: clip(req.query.v, 16),
    props: {
      step,
      via: clip(req.query.via, 8),          // sh | ps1
      arch: clip(req.query.arch, 12),
      osv: clip(req.query.osv, 12),         // macOS / Windows major version
      at: clip(req.query.at, 16),           // failing stage, for step=fail
      country,
      bot: false,
      ...(req.query.team === '1' ? { team: true } : {}),
    },
  } : {
    aid,
    event: isFile ? 'download' : 'link_click',
    platform: osOf(ua),
    app_version: null,
    props: {
      file: f,
      src: sourceOf(req.query.src, req.headers.referer),
      via: clip(req.query.via),             // landing visitor's first-touch source
      country,
      bot: BOT.test(ua) || ua === '',
      ...(req.query.team === '1' ? { team: true } : {}),
    },
  };

  // Never let analytics delay or break a download: cap the write at 1.5 s.
  const url = process.env.SUPABASE_URL, key = process.env.SUPABASE_SERVICE_KEY;
  if (url && key && req.method !== 'HEAD') {
    try {
      const sb = createClient(url, key, { auth: { persistSession: false } });
      await Promise.race([
        sb.from('events').insert(row),
        new Promise((r) => setTimeout(r, 1500)),
      ]);
    } catch (_) {}
  }
  res.setHeader('Cache-Control', 'no-store');
  if (step) return res.status(204).end();
  res.writeHead(302, { Location: FILES[f] ? await fileUrl(f) : target });
  res.end();
}
