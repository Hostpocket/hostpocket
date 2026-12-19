// Tether telemetry ingest — POST /api/t
// Accepts ONE event or a small batch from the apps' Telemetry wrapper.
// Privacy: no IP stored, no content, schema-validated event names only.
import { createClient } from '@supabase/supabase-js';
import { tooMany } from '../lib/limit.js';

const ALLOWED_EVENTS = new Set([
  'app_open', 'host_online', 'session_start', 'session_end',
  'feature_open', 'feature_action', 'pairing_completed',
  'update_installed', 'error_surfaced', 'intro_completed', 'intro_skipped',
  'intro_started', 'session_beat', 'connect_attempt', 'app_background',
  'connect_path', 'conn_drop',
  // landing page (hostpocket.vercel.app)
  'page_view', 'cta_click', 'section_view',
]);
// Coarse country (from Vercel's edge header, never the IP) on entry events.
const WITH_COUNTRY = new Set(['app_open', 'page_view']);
const MAX_BATCH = 20;
const MAX_PROPS_BYTES = 512;
const MAX_BODY_BYTES = 32 * 1024;

// The contract: which properties each event may carry, and what they look like.
// Anything else is dropped here, so "content-free" doesn't rest on the client.
const word = (v) => typeof v === 'string' && /^[A-Za-z0-9_.:/<>+-]{1,48}$/.test(v) ? v : undefined;
const oneOf = (...a) => (v) => a.includes(v) ? v : undefined;
const flag = (v) => typeof v === 'boolean' ? v : undefined;
const int = (max) => (v) => Number.isFinite(v) && v >= 0 && v <= max ? Math.round(v) : undefined;
const sid = (v) => typeof v === 'string' && /^[a-z0-9]{6,16}$/.test(v) ? v : undefined;
const variant = oneOf('short', 'full');
const COMMON = { src: word, team: flag };
const PROPS = {
  app_open: { display: oneOf('installed', 'browser'), ff: oneOf('phone', 'tablet', 'desktop'), via: word, legacy_domain: flag },
  host_online: { os: word },
  session_start: { transport: word, sid },
  session_beat: { sid, min: int(60 * 24 * 14) },
  session_end: { duration_bucket: word, clean_disconnect: flag, sid },
  feature_open: { feature: word },
  feature_action: { feature: word, action: word },
  pairing_completed: { method: word },
  update_installed: { from_version: word, to_version: word },
  error_surfaced: {
    code: word, where: word,
    type: (v) => typeof v === 'string' && /^[\w<>.,?() $-]{1,48}$/.test(v) ? v : undefined,
    // A crash frame is useful from its END (file:line).
    frame: (v) => typeof v === 'string' && /^[\w./: -]+$/.test(v.slice(-80)) ? v.slice(-80) : undefined,
  },
  intro_started: { variant },
  intro_completed: { variant },
  intro_skipped: { variant, scene: int(50), of: int(50) },
  connect_attempt: { via: word },
  connect_path: { local: word, remote: word, rtt_ms: int(60000) },
  conn_drop: { reason: word },
  page_view: { path: word, ff: oneOf('phone', 'tablet', 'desktop'), os: word, landing_domain: oneOf('new', 'legacy') },
  cta_click: { cta: word, os: word, at_s: int(86400) },
  section_view: { section: word, at_s: int(86400) },
};

export default async function handler(req, res) {
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST') return res.status(405).json({ ok: false });

  if (Number(req.headers['content-length'] ?? 0) > MAX_BODY_BYTES) return res.status(413).json({ ok: false });
  if (tooMany(req, 't', 120)) return res.status(429).json({ ok: false });

  const url = process.env.SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_KEY;
  if (!url || !key) return res.status(503).json({ ok: false, reason: 'not configured' });

  const country = String(req.headers['x-vercel-ip-country'] ?? '').slice(0, 2) || null;
  let body = req.body;
  if (typeof body === 'string') { try { body = JSON.parse(body); } catch { body = null; } }
  if (!body) return res.status(400).json({ ok: false });
  const batch = Array.isArray(body) ? body : [body];
  if (batch.length > MAX_BATCH) return res.status(413).json({ ok: false });

  const rows = [];
  for (const e of batch) {
    if (!e || typeof e !== 'object') continue;
    const { aid, event, platform, app_version: v, props } = e;
    if (!ALLOWED_EVENTS.has(event)) continue;           // schema is the contract
    if (typeof aid !== 'string' || !/^[0-9a-f-]{36}$/i.test(aid)) continue;
    const p = {};
    if (props && typeof props === 'object' && !Array.isArray(props)) {
      for (const [k, check] of Object.entries({ ...COMMON, ...PROPS[event] })) {
        if (!Object.prototype.hasOwnProperty.call(props, k)) continue;
        const v = check(props[k]);
        if (v !== undefined) p[k] = v;
      }
    }
    if (WITH_COUNTRY.has(event) && country) p.country = country;
    if (JSON.stringify(p).length > MAX_PROPS_BYTES) continue;
    if (!/^[0-9A-Za-z.+_-]{0,16}$/.test(String(v ?? ''))) continue;
    if (!/^[0-9A-Za-z_-]{0,16}$/.test(String(platform ?? ''))) continue;
    rows.push({
      aid,
      event,
      platform: String(platform ?? '').slice(0, 16),
      app_version: String(v ?? '').slice(0, 16),
      props: p,
    });
  }
  if (rows.length === 0) return res.status(200).json({ ok: true, n: 0 });

  const supabase = createClient(url, key, { auth: { persistSession: false } });
  const { error } = await supabase.from('events').insert(rows);
  if (error) return res.status(500).json({ ok: false });
  return res.status(200).json({ ok: true, n: rows.length });
}
