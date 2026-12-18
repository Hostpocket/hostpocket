// Hostpocket download + link tracker — GET /dl/<file>?src=<source>
// Logs ONE anonymous row, then 302s to the real file on GitHub Releases.
// Privacy: the IP is never stored. The row id is a hash of (secret daily
// salt + IP + user-agent), so the same person downloading twice on one day
// counts once, but nobody can be followed across days or identified.
import crypto from 'node:crypto';
import { createClient } from '@supabase/supabase-js';

const REL = 'https://github.com/ggaryaman12/tether-releases/releases/latest/download/';
const TARGETS = {
  'macos.zip': REL + 'tether-macos.zip',
  'macos.dmg': REL + 'tether-macos.dmg',
  'windows.zip': REL + 'tether-windows.zip',
  'windows-setup.exe': REL + 'tether-windows-setup.exe',
  'android.apk': REL + 'tether-android.apk',
  'linux.tar.gz': REL + 'tether-linux.tar.gz',
  // link clicks (not files): bio link, web app, GitHub
  'site': 'https://tether-topaz-ten.vercel.app/',
  'webapp': 'https://web-gold-three-59.vercel.app/',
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
    if (h.includes('tether-topaz')) return 'landing';
    if (h.includes('youtube')) return 'youtube';
    return h.slice(0, 24);
  } catch { return 'direct'; }
}

export default async function handler(req, res) {
  const f = String(req.query.f ?? '');
  const target = TARGETS[f];
  if (!target) return res.status(404).send('unknown file');

  const ua = String(req.headers['user-agent'] ?? '');
  const ip = String(req.headers['x-forwarded-for'] ?? '').split(',')[0].trim();
  const day = new Date().toISOString().slice(0, 10);
  const h = crypto.createHash('sha256')
    .update(`${process.env.DL_SALT ?? 'hp'}|${day}|${ip}|${ua}`).digest('hex');
  const aid = `${h.slice(0, 8)}-${h.slice(8, 12)}-4${h.slice(13, 16)}-8${h.slice(17, 20)}-${h.slice(20, 32)}`;

  const isFile = f.includes('.');
  const row = {
    aid,
    event: isFile ? 'download' : 'link_click',
    platform: osOf(ua),
    app_version: null,
    props: {
      file: f,
      src: sourceOf(req.query.src, req.headers.referer),
      country: String(req.headers['x-vercel-ip-country'] ?? '').slice(0, 2) || null,
      bot: BOT.test(ua) || ua === '',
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
  res.writeHead(302, { Location: target });
  res.end();
}
