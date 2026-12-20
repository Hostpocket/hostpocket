// Hostpocket analytics reader — GET /api/stats?days=14[&team=1][&from=YYYY-MM-DD]
// with the passcode in the x-dash-pass header (an address ends up in logs)
// Passcode-gated aggregates for the dashboard. Returns everything the
// dashboard renders in ONE call (volumes are small → aggregate in JS).
//
// Event families (all in the one `events` table):
//   app:      app_open, intro_*, connect_attempt, pairing_completed,
//             session_start/beat/end, feature_*, error_surfaced, …
//   landing:  page_view, section_view, cta_click          (platform=landing)
//   files:    download, link_click                        (/dl, /go tracker)
//   install:  install {step: start|downloaded|ok|fail}     (install.sh/.ps1)
//
// Team devices (ours + friends testing — tagged props.team) are excluded
// unless ?team=1, so the numbers are real users only.
import crypto from 'node:crypto';
import { createClient } from '@supabase/supabase-js';
import { tooMany } from '../lib/limit.js';

const same = (a, b) => {
  const h = (v) => crypto.createHash('sha256').update(String(v)).digest();
  return crypto.timingSafeEqual(h(a), h(b));
};

const FILE_EVENTS = new Set(['download', 'link_click']);
const LANDING_EVENTS = new Set(['page_view', 'section_view', 'cta_click']);
const NOT_APP = new Set([...FILE_EVENTS, ...LANDING_EVENTS, 'install', 'feedback']);

// Keys come from public input: only ever use OWN properties, so a value like
// "constructor" or "__proto__" can't hit Object.prototype (review #7).
const own = (o, k) => Object.prototype.hasOwnProperty.call(o, k);
const key = (k) => { k = (k == null || k === '') ? '(none)' : String(k).slice(0, 60); return k === '__proto__' ? '(proto)' : k; };
const inc = (o, k, n = 1) => { k = key(k); o[k] = (own(o, k) ? o[k] : 0) + n; };
const add = (o, k, v) => { k = key(k); if (!own(o, k)) o[k] = new Set(); o[k].add(v); };
const sizes = (o) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, v.size]));

function bucket(min) {
  if (min < 1) return '<1m';
  if (min < 5) return '1-5m';
  if (min < 30) return '5-30m';
  if (min < 120) return '30m-2h';
  return '>2h';
}

export default async function handler(req, res) {
  res.setHeader('Cache-Control', 'no-store');
  // Fail CLOSED: a missing DASH_PASS must not mean "no password" (review #8).
  const pass = process.env.DASH_PASS;
  if (!pass || !same(req.headers['x-dash-pass'] ?? '', pass)) {
    // Guessing is slow: 10 wrong tries a minute.
    return res.status(tooMany(req, 's', 10) ? 429 : 401).json({ ok: false });
  }
  const url = process.env.SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_KEY;
  if (!url || !key) return res.status(503).json({ ok: false, reason: 'not configured' });

  const days = Math.min(parseInt(req.query.days ?? '14', 10) || 14, 90);
  let since = new Date(Date.now() - days * 864e5).toISOString();
  const from = String(req.query.from ?? '');
  if (/^\d{4}-\d{2}-\d{2}$/.test(from) && from > since.slice(0, 10)) since = `${from}T00:00:00Z`;
  const includeTeam = req.query.team === '1';
  const supabase = createClient(url, key, { auth: { persistSession: false } });

  // PostgREST caps rows per response (1,000 by default), so read pages until
  // one comes back empty. Newest first: if the cap is hit, the oldest go. The
  // fixed end and the id keep pages from shifting while events arrive.
  const until = new Date().toISOString();
  const MAX_ROWS = 50000;
  const raw = [];
  let error = null;
  while (raw.length < MAX_ROWS) {
    const r = await supabase
      .from('events')
      .select('ts, aid, event, platform, app_version, props')
      .gte('ts', since)
      .lte('ts', until)
      .order('ts', { ascending: false })
      .order('id', { ascending: false })
      .range(raw.length, raw.length + 999);
    if (r.error) { error = r.error; break; }
    if (!r.data.length) break;
    raw.push(...r.data);
  }
  if (error) {
    // Most common cause on the free tier: the Supabase project auto-paused.
    return res.status(500).json({ ok: false, reason: 'database', detail: error.message });
  }

  const truncated = raw.length >= MAX_ROWS;   // review #12: say so, never silently
  raw.reverse();                            // aggregation below expects oldest → newest

  // ---- team exclusion: any device that EVER sent a team-tagged event ----
  const teamAids = new Set();
  for (const e of raw) if (e.props?.team) teamAids.add(e.aid);
  const data = includeTeam ? raw : raw.filter((e) => !teamAids.has(e.aid));
  for (const e of data) e.props ??= {};

  // ================= downloads + link clicks (/dl, /go) =================
  const dl = { files: {}, sources: {}, via: {}, countries: {}, os: {}, byDay: {}, people: new Set(), bots: 0, clicks: {}, clickSources: {} };
  // ================= installer (install.sh / install.ps1) =================
  const inst = { start: new Set(), downloaded: new Set(), ok: new Set(), fail: new Set(), failAt: {}, byOs: {}, okByOs: {}, arch: {} };
  // ================= landing page =================
  const land = { visitors: new Set(), viewers: new Set(), views: 0, src: {}, os: {}, ff: {}, countries: {}, legacy: new Set(), sections: {}, ctas: {}, ctaPeople: {}, byDay: {} };

  // ================= app =================
  const byDay = {}, featUsers = {}, featHits = {}, platforms = {}, versions = {};
  const errors = {}, actions = {}, appSrc = {}, display = {}, formf = {}, appCountries = {};
  const connectVia = {};
  const legacyApp = new Set();
  const step = {
    app_open: new Set(), connect_attempt: new Set(), pairing_completed: new Set(),
    session_start: new Set(), engaged1: new Set(), engaged5: new Set(),
  };
  const intro = { started: new Set(), completed: new Set(), skipped: new Set(), skipAt: {}, tapBegin: new Set() };
  const introVar = Object.create(null);  // variant (short|full) -> { started, completed, skipped } Sets
  const sessions = Object.create(null);          // sid -> { aid, min, ended }
  const legacyDurations = {};   // old clients: session_end buckets without sid
  const firstSeen = {}, seenDays = {};
  const move = { shown: new Set(), tap: new Set() };
  const updates = {};
  const conn = { paths: {}, rtts: [], drops: 0, dropReasons: {} };
  const feedback = [];                 // newest last (data is ascending)
  const moods = {};
  const lastVer = {};                  // aid -> { platform, v } (latest seen)
  const errByVer = Object.create(null);                 // version -> { code -> n }
  const crashes = {};                  // "type @ frame (vX)" -> n

  let badRows = 0;
  for (const e of data) {
    try {
    const p = e.props;
    const day = e.ts.slice(0, 10);

    if (FILE_EVENTS.has(e.event)) {
      if (p.bot) { dl.bots++; continue; }
      if (e.event === 'link_click') {
        inc(dl.clicks, p.file); inc(dl.clickSources, p.src);
        continue;
      }
      dl.people.add(e.aid);
      inc(dl.files, p.file); inc(dl.sources, p.src); inc(dl.os, e.platform);
      if (p.via) inc(dl.via, p.via);
      if (p.country) inc(dl.countries, p.country);
      inc(dl.byDay, day);
      continue;
    }

    if (e.event === 'feedback') {
      feedback.push({ ts: e.ts, mood: p.mood ?? null, text: p.text ?? '', v: e.app_version, platform: e.platform, country: p.country ?? null });
      inc(moods, p.mood ?? '(note only)');
      continue;
    }

    if (e.event === 'install') {
      const s = p.step;
      if (own(inst, s) && inst[s] instanceof Set) inst[s].add(e.aid);
      if (s === 'start') { add(inst.byOs, e.platform, e.aid); if (p.arch) inc(inst.arch, `${e.platform} ${p.arch}`); }
      if (s === 'ok') add(inst.okByOs, e.platform, e.aid);
      if (s === 'fail') inc(inst.failAt, `${e.platform}: ${p.at || '?'}`);
      continue;
    }

    if (LANDING_EVENTS.has(e.event)) {
      land.visitors.add(e.aid);
      if (e.event === 'page_view') {
        land.views++; land.viewers.add(e.aid);
        add(land.src, p.src, e.aid); add(land.os, p.os, e.aid); add(land.ff, p.ff, e.aid);
        if (p.country) add(land.countries, p.country, e.aid);
        if (p.landing_domain === 'legacy') land.legacy.add(e.aid);
        add(land.byDay, day, e.aid);
      } else if (e.event === 'section_view') {
        add(land.sections, p.section, e.aid);
      } else {
        inc(land.ctas, p.cta); add(land.ctaPeople, p.cta, e.aid);
      }
      continue;
    }

    if (NOT_APP.has(e.event) || e.platform === 'probe' || e.platform === 'landing') continue;

    // ---------------- app events ----------------
    add(byDay, day, e.aid);
    add(seenDays, e.aid, day);
    if (!firstSeen[e.aid] || day < firstSeen[e.aid]) firstSeen[e.aid] = day;
    if (e.platform) add(platforms, e.platform, e.aid);
    if (e.app_version) {
      add(versions, e.app_version, e.aid);
      lastVer[e.aid] = { platform: e.platform, v: e.app_version };
    }

    switch (e.event) {
      case 'app_open':
        step.app_open.add(e.aid);
        if (p.src) add(appSrc, p.src, e.aid);
        if (p.display) add(display, p.display, e.aid);
        if (p.ff) add(formf, p.ff, e.aid);
        if (p.country) add(appCountries, p.country, e.aid);
        if (p.legacy_domain) legacyApp.add(e.aid);
        break;
      case 'intro_started': intro.started.add(e.aid); if (p.variant) ((introVar[p.variant] ??= { started: new Set(), completed: new Set(), skipped: new Set() }).started.add(e.aid)); break;
      case 'intro_completed': intro.completed.add(e.aid); intro.started.add(e.aid); if (p.variant) ((introVar[p.variant] ??= { started: new Set(), completed: new Set(), skipped: new Set() }).completed.add(e.aid)); break;
      case 'intro_skipped':
        intro.skipped.add(e.aid); intro.started.add(e.aid);
        if (p.variant) ((introVar[p.variant] ??= { started: new Set(), completed: new Set(), skipped: new Set() }).skipped.add(e.aid));
        if (p.scene != null) inc(intro.skipAt, `scene ${Number(p.scene) + 1}/${p.of ?? '?'}`);
        break;
      case 'connect_attempt':
        step.connect_attempt.add(e.aid); inc(connectVia, p.via);
        break;
      case 'pairing_completed': step.pairing_completed.add(e.aid); break;
      case 'session_start':
        step.session_start.add(e.aid);
        // Older clients have no connect_attempt event: a connection implies one.
        step.connect_attempt.add(e.aid);
        if (p.sid) sessions[p.sid] ??= { aid: e.aid, min: 0, ended: false };
        break;
      case 'session_beat':
        if (p.sid) {
          const s = (sessions[p.sid] ??= { aid: e.aid, min: 0, ended: false });
          s.min = Math.max(s.min, Number(p.min) || 0);
        }
        break;
      case 'session_end':
        if (p.sid && sessions[p.sid]) {
          sessions[p.sid].ended = true;
        } else if (p.duration_bucket) {
          inc(legacyDurations, p.duration_bucket);
        }
        break;
      case 'feature_open':
        if (p.feature) { add(featUsers, p.feature, e.aid); inc(featHits, p.feature); }
        break;
      case 'feature_action':
        if (p.feature === 'move') { if (own(move, p.action)) move[p.action].add(e.aid); break; }
        if (p.feature === 'intro' && p.action === 'tap_begin') { intro.tapBegin.add(e.aid); break; }
        if (p.feature && p.action) inc(actions, `${p.feature}.${p.action}`);
        break;
      case 'error_surfaced':
        if (p.code) {
          inc(errors, p.code);
          inc((errByVer[e.app_version || '?'] ??= {}), p.code);
          if (p.code === 'crash') inc(crashes, `${p.type ?? '?'} @ ${p.frame || '?'} (${p.where ?? ''} v${e.app_version})`);
        }
        break;
      case 'update_installed': inc(updates, `${p.from_version} → ${p.to_version}`); break;
      case 'connect_path': {
        // host = same network · srflx/prflx = direct through NAT · relay = TURN
        const kind = p.local === 'tunnel' ? 'through our server (no direct way)' : (p.local === 'relay' || p.remote === 'relay') ? 'relay'
          : (p.local === 'host' && p.remote === 'host') ? 'same network'
          : 'direct over internet';
        inc(conn.paths, kind);
        const r = Number(p.rtt_ms);
        if (Number.isFinite(r) && r >= 0 && r < 10000) conn.rtts.push(r);
        break;
      }
      case 'conn_drop': conn.drops++; inc(conn.dropReasons, p.reason); break;
    }
    } catch (_) { badRows++; }
  }

  // ---- sessions: length from the last heartbeat (or end) per sid ----
  const durations = { ...legacyDurations };
  const mins = [];
  for (const s of Object.values(sessions)) {
    inc(durations, bucket(s.min));
    mins.push(s.min);
    if (s.min >= 1) step.engaged1.add(s.aid);
    if (s.min >= 5) step.engaged5.add(s.aid);
  }
  // legacy session_end with a ≥1m bucket also counts as engaged
  // (can't attribute to a device without sid — skip; new clients send sid).
  mins.sort((a, b) => a - b);
  const median = mins.length ? mins[Math.floor(mins.length / 2)] : 0;

  // ---- activation funnel (unique devices) ----
  const order = [
    ['app_open', 'Opened app'],
    ['connect_attempt', 'Tried to connect'],
    ['session_start', 'Connected'],
    ['engaged1', 'Stayed ≥ 1 min'],
    ['engaged5', 'Stayed ≥ 5 min'],
  ];
  const top = step.app_open.size || 1;
  const funnel = order.map(([k, label], i) => {
    const n = step[k].size;
    const prev = i === 0 ? n : step[order[i - 1][0]].size;
    return {
      step: k, label, users: n,
      pct_of_top: Math.round((n / top) * 100),
      dropoff_from_prev: prev > 0 ? Math.max(0, Math.round((1 - n / prev) * 100)) : 0,
    };
  });

  // ---- retention: of devices first seen ≥2 days ago, how many came back ----
  let cohort = 0, returned = 0;
  const twoDaysAgo = new Date(Date.now() - 2 * 864e5).toISOString().slice(0, 10);
  for (const aid in firstSeen) {
    if (firstSeen[aid] <= twoDaysAgo) {
      cohort++;
      if (seenDays[aid].size > 1) returned++;
    }
  }

  // ---- D1 / D7 cohorts: of devices first seen on day X, how many were
  // active again exactly the next day (D1) / any day within days 1–7 (D7).
  const addDays = (d, n) => new Date(Date.parse(d) + n * 864e5).toISOString().slice(0, 10);
  const today = new Date().toISOString().slice(0, 10);
  const cohortsMap = {};
  for (const aid in firstSeen) {
    const d0 = firstSeen[aid];
    const c = (cohortsMap[d0] ??= { day: d0, new: 0, d1: 0, d7: 0, d1_ready: addDays(d0, 1) < today, d7_ready: addDays(d0, 7) < today });
    c.new++;
    const ds = seenDays[aid];
    if (ds.has(addDays(d0, 1))) c.d1++;
    for (let i = 1; i <= 7; i++) if (ds.has(addDays(d0, i))) { c.d7++; break; }
  }
  const cohorts = Object.values(cohortsMap).sort((a, b) => (a.day < b.day ? 1 : -1));

  // ---- update adoption: each device's latest version vs current release ----
  let current = {};
  try {
    const r = await fetch('https://raw.githubusercontent.com/ggaryaman12/tether-releases/main/versions.json', { cache: 'no-store', signal: AbortSignal.timeout(2500) });
    if (r.ok) current = await r.json();
  } catch (_) {}
  const platKey = (pl) => ({ web: 'web', macOS: 'macos', windows: 'windows', android: 'android', linux: 'linux' }[pl] ?? pl);
  const adoption = {};
  for (const { platform, v } of Object.values(lastVer)) {
    const k = platKey(platform);
    const a = (adoption[k] ??= { current: current[k] ?? null, on_current: 0, outdated: 0, versions: {} });
    inc(a.versions, v);
    if (a.current && v === a.current) a.on_current++; else a.outdated++;
  }

  const featureRank = Object.entries(featUsers)
    .map(([f, s]) => ({ feature: f, users: s.size, hits: featHits[f] ?? 0 }))
    .sort((a, b) => b.users - a.users);

  // ---- landing funnel ----
  const seenDl = land.sections.download?.size ?? 0;
  const ctaPeople = sizes(land.ctaPeople);
  const sumPeople = (pred) => {
    const s = new Set();
    for (const [k, v] of Object.entries(land.ctaPeople)) if (pred(k)) for (const a of v) s.add(a);
    return s.size;
  };
  const landing = {
    visitors: land.visitors.size,
    views: land.views,
    legacy_domain_visitors: land.legacy.size,
    by_source: sizes(land.src), by_os: sizes(land.os), by_device: sizes(land.ff),
    countries: sizes(land.countries), by_day: sizes(land.byDay),
    sections: sizes(land.sections), ctas: land.ctas, cta_people: ctaPeople,
    funnel: [
      { label: 'Visited', users: land.viewers.size },
      { label: 'Reached download section', users: seenDl },
      { label: 'Clicked download / copied install', users: sumPeople((k) => k.startsWith('download:') || k.startsWith('copy_install')) },
      { label: 'Opened web app', users: sumPeople((k) => k === 'open_webapp') },
      { label: 'Played the film', users: sumPeople((k) => k === 'film_play') },
    ],
  };

  // ---- installer funnel ----
  const install = {
    started: inst.start.size, downloaded: inst.downloaded.size,
    succeeded: inst.ok.size, failed: inst.fail.size,
    success_pct: inst.start.size ? Math.round((inst.ok.size / inst.start.size) * 100) : 0,
    by_os: sizes(inst.byOs), ok_by_os: sizes(inst.okByOs),
    fail_at: inst.failAt, arch: inst.arch,
  };

  // ---- GitHub release-asset counts (public API; includes bots + Sparkle) ----
  let downloads = null;
  try {
    const r = await fetch(
      'https://api.github.com/repos/ggaryaman12/tether-releases/releases?per_page=100',
      { headers: { 'User-Agent': 'hostpocket-dashboard' }, signal: AbortSignal.timeout(3000) });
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
          // Mirrors/scanners fetch every asset of every release once.
          human += Math.max(0, a.download_count - 1);
        }
        byVersion[rel.tag_name] = v;
      }
      downloads = { total, human, byAsset, byVersion };
    }
  } catch (_) {}

  return res.status(200).json({
    ok: true,
    days, since: since.slice(0, 10), truncated, bad_rows: badRows,
    team: { excluded: includeTeam ? 0 : teamAids.size, included: includeTeam },
    downloads,
    tracked: {
      total: Object.values(dl.files).reduce((a, b) => a + b, 0),
      unique_people: dl.people.size, bots_filtered: dl.bots,
      files: dl.files, sources: dl.sources, via: dl.via, countries: dl.countries, os: dl.os,
      byDay: dl.byDay, clicks: dl.clicks, clickSources: dl.clickSources,
    },
    install,
    landing,
    total_events: data.filter((e) => !NOT_APP.has(e.event) && e.platform !== 'probe' && e.platform !== 'landing').length,
    unique_devices: Object.keys(firstSeen).length,
    dau: sizes(byDay),
    acquisition: {
      app_source: sizes(appSrc), display: sizes(display), device: sizes(formf),
      countries: sizes(appCountries), legacy_domain_devices: legacyApp.size,
      move_banner: { shown: move.shown.size, tapped: move.tap.size },
    },
    featureRank,
    actions,
    connect_via: connectVia,
    platforms: sizes(platforms),
    versions: sizes(versions),
    updates,
    durations,
    sessions: { count: mins.length, median_min: median },
    connection: (() => {
      const r = conn.rtts.slice().sort((a, b) => a - b);
      const q = (f) => (r.length ? r[Math.min(r.length - 1, Math.floor(r.length * f))] : null);
      return {
        paths: conn.paths, rtt_median_ms: q(0.5), rtt_p90_ms: q(0.9), samples: r.length,
        drops: conn.drops, drop_reasons: conn.dropReasons,
        drops_per_session: mins.length ? +(conn.drops / mins.length).toFixed(2) : 0,
        ice_failed_first_connect: errors.ice_failed ?? 0,
      };
    })(),
    errors,
    errors_by_version: errByVer,
    crashes,
    adoption,
    cohorts,
    feedback: { moods, latest: feedback.slice(-30).reverse() },
    funnel,
    intro: {
      started: intro.started.size, completed: intro.completed.size, skipped: intro.skipped.size,
      tapped_begin: intro.tapBegin.size,
      abandoned: Math.max(0, intro.started.size - intro.completed.size - intro.skipped.size),
      skip_pct: intro.started.size ? Math.round((intro.skipped.size / intro.started.size) * 100) : 0,
      skip_at: intro.skipAt,
      by_variant: Object.fromEntries(Object.entries(introVar).map(([k, v]) => [k, {
        started: v.started.size, completed: v.completed.size, skipped: v.skipped.size,
        finish_pct: v.started.size ? Math.round((v.completed.size / v.started.size) * 100) : 0,
      }])),
    },
    retention: { cohort, returned, rate_pct: cohort ? Math.round((returned / cohort) * 100) : 0 },
  });
}
