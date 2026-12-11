// Tether analytics reader — GET /api/stats?pass=…&days=14
// Passcode-gated aggregates for the dashboard. Returns everything the
// dashboard renders in ONE call (few users → cheap queries are fine).
import { createClient } from '@supabase/supabase-js';

export default async function handler(req, res) {
  if ((req.query.pass ?? '') !== (process.env.DASH_PASS ?? '')) {
    return res.status(401).json({ ok: false });
  }
  const url = process.env.SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_KEY;
  if (!url || !key) return res.status(503).json({ ok: false, reason: 'not configured' });

  const days = Math.min(parseInt(req.query.days ?? '14', 10) || 14, 90);
  const since = new Date(Date.now() - days * 864e5).toISOString();
  const supabase = createClient(url, key, { auth: { persistSession: false } });

  // Pull the window once, aggregate in the function (volumes are tiny at
  // this stage; move to SQL views when they aren't).
  const { data, error } = await supabase
    .from('events')
    .select('ts, aid, event, platform, app_version, props')
    .gte('ts', since)
    .order('ts', { ascending: false })
    .limit(20000);
  if (error) {
    // Most common cause on the free tier: the Supabase project auto-paused
    // after a week idle. Say so instead of a bare 500.
    return res.status(500).json({ ok: false, reason: 'database', detail: error.message });
  }

  const byDay = {};        // day -> Set aid (DAU)
  const featUsers = {};    // feature -> Set aid  (reach)
  const featHits = {};     // feature -> count    (usage volume)
  const platforms = {};    // platform -> Set aid
  const versions = {};     // version -> Set aid
  const durations = {};    // bucket -> count
  const errors = {};       // code -> count
  const actions = {};      // feature.action -> count (deepest usage)
  // Onboarding + activation funnel, by UNIQUE devices reaching each step.
  const step = {
    app_open: new Set(), intro_completed: new Set(), pairing_completed: new Set(),
    session_start: new Set(), session_end: new Set(),
  };
  const introSkips = new Set();
  const firstSeen = {};    // aid -> earliest day  (for retention)
  const seenDays = {};     // aid -> Set of active days

  for (const e of data) {
    const day = e.ts.slice(0, 10);
    (byDay[day] ??= new Set()).add(e.aid);
    (seenDays[e.aid] ??= new Set()).add(day);
    if (!firstSeen[e.aid] || day < firstSeen[e.aid]) firstSeen[e.aid] = day;
    if (e.platform) (platforms[e.platform] ??= new Set()).add(e.aid);
    if (e.app_version) (versions[e.app_version] ??= new Set()).add(e.aid);
    if (e.event === 'feature_open' && e.props.feature) {
      (featUsers[e.props.feature] ??= new Set()).add(e.aid);
      featHits[e.props.feature] = (featHits[e.props.feature] ?? 0) + 1;
    }
    if (e.event === 'feature_action' && e.props.feature && e.props.action) {
      const k = `${e.props.feature}.${e.props.action}`;
      actions[k] = (actions[k] ?? 0) + 1;
    }
    if (e.event === 'session_end' && e.props.duration_bucket) {
      durations[e.props.duration_bucket] = (durations[e.props.duration_bucket] ?? 0) + 1;
    }
    if (e.event === 'error_surfaced' && e.props.code) {
      errors[e.props.code] = (errors[e.props.code] ?? 0) + 1;
    }
    if (e.event === 'intro_skipped') introSkips.add(e.aid);
    if (e.event in step) step[e.event].add(e.aid);
  }

  const setCounts = (o) =>
    Object.fromEntries(Object.entries(o).map(([k, v]) => [k, v.size]));

  // Funnel with per-step drop-off (where we lose people).
  const order = ['app_open', 'intro_completed', 'pairing_completed', 'session_start', 'session_end'];
  const labels = {
    app_open: 'Opened app', intro_completed: 'Finished intro',
    pairing_completed: 'Paired a device', session_start: 'First connection',
    session_end: 'Completed a session',
  };
  const top = step.app_open.size || 1;
  const funnel = order.map((k, i) => {
    const n = step[k].size;
    const prev = i === 0 ? n : step[order[i - 1]].size;
    return {
      step: k, label: labels[k], users: n,
      pct_of_top: Math.round((n / top) * 100),
      dropoff_from_prev: prev > 0 ? Math.round((1 - n / prev) * 100) : 0,
    };
  });
  const introReach = step.app_open.size || 1;
  const introDrop = Math.round((introSkips.size / introReach) * 100);

  // Simple retention: of devices first seen ≥2 days ago, how many returned
  // on a later day (came-back rate).
  let cohort = 0, returned = 0;
  const twoDaysAgo = new Date(Date.now() - 2 * 864e5).toISOString().slice(0, 10);
  for (const aid in firstSeen) {
    if (firstSeen[aid] <= twoDaysAgo) {
      cohort++;
      if (seenDays[aid].size > 1) returned++;
    }
  }

  // Feature ranking: reach (unique) is the honest "most used".
  const featureRank = Object.entries(featUsers)
    .map(([f, s]) => ({ feature: f, users: s.size, hits: featHits[f] ?? 0 }))
    .sort((a, b) => b.users - a.users);

  // Downloads: GitHub release-asset counts (public API, no token needed).
  // macos.zip includes Sparkle auto-update downloads.
  let downloads = null;
  try {
    const r = await fetch(
      'https://api.github.com/repos/ggaryaman12/tether-releases/releases?per_page=100',
      { headers: { 'User-Agent': 'hostpocket-dashboard' } });
    if (r.ok) {
      const rels = await r.json();
      const byAsset = {}, byVersion = {};
      let total = 0, human = 0;
      for (const rel of rels) {
        let v = 0;
        for (const a of rel.assets || []) {
          const k = a.name.replace(/^tether-/, '').replace(/-[0-9.]+(?=\.)/, '');
          byAsset[k] = (byAsset[k] || 0) + a.download_count;
          v += a.download_count;
          total += a.download_count;
          // Mirrors/scanners fetch every asset of every release exactly once;
          // only downloads above that baseline are likely people (or updates).
          human += Math.max(0, a.download_count - 1);
        }
        byVersion[rel.tag_name] = v;
      }
      downloads = { total, human, byAsset, byVersion };
    }
  } catch (_) {}

  return res.status(200).json({
    ok: true,
    downloads,
    days,
    total_events: data.length,
    unique_devices: Object.keys(firstSeen).length,
    dau: setCounts(byDay),
    featureRank,
    actions,
    platforms: setCounts(platforms),
    versions: setCounts(versions),
    durations,
    errors,
    funnel,
    intro: { reached: introReach, skipped: introSkips.size, skip_pct: introDrop },
    retention: { cohort, returned, rate_pct: cohort ? Math.round((returned / cohort) * 100) : 0 },
  });
}
