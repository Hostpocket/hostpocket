// Tether telemetry ingest — POST /api/t
// Accepts ONE event or a small batch from the apps' Telemetry wrapper.
// Privacy: no IP stored, no content, schema-validated event names only.
import { createClient } from '@supabase/supabase-js';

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

export default async function handler(req, res) {
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST') return res.status(405).json({ ok: false });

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
    // Props schema (review #7): ≤16 snake_case keys, scalar values only,
    // strings ≤48 chars. Anything else is dropped — "content-free" enforced
    // here, not just promised by the client.
    const p = {};
    if (props && typeof props === 'object' && !Array.isArray(props)) {
      for (const [k, v] of Object.entries(props).slice(0, 16)) {
        if (!/^[a-z][a-z0-9_]{0,23}$/.test(k)) continue;
        if (typeof v === 'string') {
          // A crash frame is useful from its END (file:line).
          if (k === 'frame') { p[k] = v.slice(-80); continue; }
          if (k === 'variant' && !/^(short|full)$/.test(v)) continue;
          if (k === 'sid' && !/^[a-z0-9]{6,16}$/.test(v)) continue;
          p[k] = v.slice(0, 48);
        }
        else if (typeof v === 'boolean') p[k] = v;
        else if (typeof v === 'number' && Number.isFinite(v)) p[k] = Math.max(-1e9, Math.min(1e9, v));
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
