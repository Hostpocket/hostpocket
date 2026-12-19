// Daily keep-alive (Vercel Cron, see vercel.json). Supabase's free tier
// pauses a project after ~7 days without database activity, which silently
// stops all analytics (it happened once). One tiny read a day prevents it.
import { createClient } from '@supabase/supabase-js';

export default async function handler(req, res) {
  const url = process.env.SUPABASE_URL, key = process.env.SUPABASE_SERVICE_KEY;
  if (!url || !key) return res.status(503).json({ ok: false });
  const sb = createClient(url, key, { auth: { persistSession: false } });
  const { error } = await sb.from('events').select('aid').limit(1);
  return res.status(error ? 500 : 200).json({ ok: !error });
}
