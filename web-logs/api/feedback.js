// Hostpocket in-app feedback — POST /api/feedback
// Anonymous: stores only the mood, the note the user typed (≤500 chars), the
// app version and platform. No device id, no IP. Shown on the dashboard.
import crypto from 'node:crypto';
import { createClient } from '@supabase/supabase-js';
import { tooMany } from '../lib/limit.js';

const MOODS = new Set(['love', 'ok', 'broken']);
const clean = (v) => String(v ?? '').replace(/[^0-9A-Za-z.+_-]/g, '').slice(0, 16);

export default async function handler(req, res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  if (req.method === 'OPTIONS') {
    res.setHeader('Access-Control-Allow-Methods', 'POST, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
    return res.status(204).end();
  }
  if (req.method !== 'POST') return res.status(405).json({ ok: false });
  if (Number(req.headers['content-length'] ?? 0) > 8192) return res.status(413).json({ ok: false });
  if (tooMany(req, 'f', 5)) return res.status(429).json({ ok: false });
  const url = process.env.SUPABASE_URL, key = process.env.SUPABASE_SERVICE_KEY;
  if (!url || !key) return res.status(503).json({ ok: false });

  let b = req.body;
  if (typeof b === 'string') { try { b = JSON.parse(b); } catch { b = null; } }
  if (!b || typeof b !== 'object') return res.status(400).json({ ok: false });
  const mood = MOODS.has(b.mood) ? b.mood : null;
  const text = String(b.text ?? '').replace(/\s+/g, ' ').trim().slice(0, 500);
  if (!mood && !text) return res.status(400).json({ ok: false });

  const sb = createClient(url, key, { auth: { persistSession: false } });
  const { error } = await sb.from('events').insert({
    aid: crypto.randomUUID(),              // per-message, not per-device
    event: 'feedback',
    platform: clean(b.platform),
    app_version: clean(b.version),
    props: {
      mood, text,
      ...(b.team === true ? { team: true } : {}),   // QA/team feedback stays out of real numbers
      country: String(req.headers['x-vercel-ip-country'] ?? '').slice(0, 2) || null,
    },
  });
  if (error) return res.status(500).json({ ok: false });
  return res.status(200).json({ ok: true });
}
