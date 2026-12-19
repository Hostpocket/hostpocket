// Requests per minute per visitor, kept in this server's memory only: the
// address is hashed with a key that dies with the process, never stored or
// logged. Best effort (each server instance counts for itself), enough to stop
// one script from filling the database.
import crypto from 'node:crypto';

const secret = crypto.randomBytes(16);
const seen = new Map();
let minute = 0;

export function tooMany(req, bucket, perMinute, now = Date.now()) {
  const m = Math.floor(now / 60000);
  if (m !== minute) { minute = m; seen.clear(); }
  if (seen.size > 20000) return true; // flood from many addresses at once
  const ip = String(req.headers['x-forwarded-for'] ?? '').split(',')[0].trim();
  const k = bucket + crypto.createHmac('sha256', secret).update(ip).digest('base64').slice(0, 16);
  const n = (seen.get(k) ?? 0) + 1;
  seen.set(k, n);
  return n > perMinute;
}
