# Tether — Usage Analytics & Session Telemetry Plan

Status: PROPOSAL — to be discussed before implementation.
Owner: Aryaman. Prepared: 2026-07-13.

## 1. Why

Tether is free today. Before deciding between paid tiers or an ads model, we
need evidence of adoption and usability: how often people connect, for how
long, on which platforms, and which features they actually use. This document
plans that measurement layer without compromising the product's core promise:
**we can see your screen pixels and keystrokes flow through the app, and we
deliberately measure none of it.**

## 2. Privacy principles (non-negotiable)

1. **No content, ever.** No screen frames, no keystrokes, no clipboard text,
   no terminal output, no file paths, no URLs the user opens, no app names
   beyond our own feature identifiers.
2. **No identity.** No email, no name, no account. The analytics ID is a
   random UUID generated on first launch — it is NOT the pairing device ID
   (THR-…), so analytics data can never be joined against relay traffic.
3. **No precise location / IP retention.** Country-level at most (derived at
   ingest, IP discarded), which Aptabase/PostHog do by default.
4. **User-facing time logs stay local.** The per-session "connected time"
   history (SessionLog, shipped v0.14.8) lives in device storage only and is
   shown to the user in the USAGE screen. Analytics receives only coarse
   duration buckets, never the record list.
5. **Visible + optional.** A settings toggle ("Share anonymous usage stats"),
   on by default with a first-run notice, off = zero events. The event
   schema below is the complete list; anything new gets added to this doc first.

## 3. What we measure

### Events (complete schema)

| Event                | Properties                                   | Answers |
|----------------------|----------------------------------------------|---------|
| `app_open`           | platform, app_version                        | DAU/WAU/MAU, platform split |
| `host_online`        | os (mac/win)                                 | supply side of the network |
| `session_start`      | transport (p2p/relay), platform              | connects per user/day |
| `session_end`        | duration_bucket (<1m, 1–5m, 5–30m, 30m–2h, >2h), clean_disconnect (bool) | stickiness, stability |
| `feature_open`       | feature (screen, terminal, board, control, monitor, usage) | which surfaces earn their place |
| `feature_action`     | feature + action (e.g. control.volume, control.sleep, board.resume, terminal.new, screen.display_switch) | depth of use per surface |
| `pairing_completed`  | method (qr/manual)                           | onboarding funnel |
| `update_installed`   | from_version, to_version                     | release adoption speed |
| `error_surfaced`     | code (enum only, e.g. `auth_timeout`, `ice_failed`) | reliability ranking |

Explicitly absent: session IDs joinable to relay logs, hostnames, screen
resolutions tied to IDs, per-keystroke or per-touch anything, MCP/agent
session names or project paths.

### Retention math the events unlock

- D1/D7/D30 retention from `app_open` by first-seen cohort.
- Feature adoption: % of users with ≥1 `feature_open(X)` in week N.
- Session length distribution from duration buckets (good enough for
  product decisions; precision would cost privacy).
- Funnel: install → pairing_completed → first session_start → D7 return.

## 4. Platform choice

### Requirements

Free/open-source, self-hostable on our existing EC2 (52.66.24.29 box already
runs the relay), Flutter SDK or trivial HTTP API, event-level product
analytics (not just page views), dashboards readable by a non-analyst.

### Options considered

| Option | Fit | Notes |
|---|---|---|
| **Aptabase** (recommended) | ★★★★★ | Open source, *built for apps* (official `aptabase_flutter` SDK — one init + `trackEvent`). Privacy-first by design: no IP stored, country-level only, anonymous session model matching exactly our schema. Self-host = single Docker compose (ClickHouse + API, runs fine alongside the relay on the same box). Dashboards out of the box. |
| **PostHog** | ★★★★ | Much richer (funnels, retention tables, feature flags, session cohorts). Flutter SDK exists. Self-hosting is heavy (multi-service, ~4 GB RAM minimum — likely a second box); their Cloud free tier (1M events/mo) would cover us for a long time but is a third party holding the data. Good "phase 2" if Aptabase's simple dashboards stop being enough. |
| **Umami / Plausible** | ★★ | Excellent lightweight *web* analytics; custom events exist but product-analytics depth (funnels, cohorts, per-user event streams) is weak. Fine for the marketing site, wrong tool for in-app usage. |
| **Countly CE** | ★★★ | Mobile-analytics veteran, self-hostable, but the community edition is feature-gated and the stack (MongoDB + Node) is heavier than Aptabase for the same answers. |
| **Matomo** | ★★ | Web-first, PHP stack, event API exists but app analytics is an afterthought. |
| **Roll our own** (relay + SQLite/Postgres + Grafana or Metabase) | ★★★ | Maximum control and zero third-party code; we already own a Rust axum server, so a `/t` ingest endpoint + a nightly rollup is a weekend. But dashboards, retention math, and dedup are exactly the undifferentiated work Aptabase already did — build this only if we later outgrow or distrust everything hosted. |

### Recommendation (REVISED 2026-07-15 — server must stay clean)

Constraint change: the EC2 is becoming a SaaS server — NOTHING extra may run
on it (no Docker, no DB, no RAM). Self-hosted Aptabase is OUT. New shape:

**Everything on Vercel free tier + a free external DB. Zero cost, zero load
on our server, fully ours:**

- **Ingest**: a Vercel serverless function (`/api/t`) receives events
  (anonymous UUID, event name, tiny props), validates against the schema
  in §3, inserts into the DB. Rate-limited, fail-silent.
- **Database**: Supabase free Postgres (500 MB ≈ years of events at our
  scale) — or Turso (SQLite, 5 GB free) if we prefer. Not on our server.
- **Dashboard**: our own page (same liquid-glass style as web-logs) on a
  secret Vercel route: DAU/WAU, feature ranking, session-duration buckets,
  version adoption, error counts — plus the LIVE LOGS console merged in,
  so one place answers "what's happening" and "what happened".
- **Apps**: the thin `Telemetry` wrapper (consent-gated) posts to `/api/t`.

Fallback if we outgrow it: PostHog Cloud free tier (1M events/mo) via the
same wrapper — one env var flip, no app change.

**Phase 1 (superseded): ~~self-hosted Aptabase~~** on the existing EC2.
- `docker compose` next to the relay; nginx already terminates TLS for
  `*.sslip.io`, add `analytics.` vhost.
- `aptabase_flutter` in the app behind our own thin `Telemetry` wrapper class
  so the vendor is swappable and the settings toggle gates every call.
- Web build uses the same wrapper (Aptabase supports web).

**Phase 2 (if/when needed): PostHog Cloud free tier** for funnel/retention
depth, fed by the same `Telemetry` wrapper (dual-write or migrate). Decide
after we have ~4 weeks of Aptabase data and know which questions we can't
answer.

**The user-facing session log stays local regardless of platform** — it's a
product feature (USAGE → CONNECTED TIME), not telemetry.

## 5. Architecture

```
 Flutter apps (iOS / Android / macOS / Windows / Web)
        │  Telemetry.track('feature_open', {feature: 'screen'})
        ▼
 lib/core/telemetry.dart     ← single wrapper: consent gate, schema constants,
        │                       anonymous UUID, no-op when toggle off
        ▼
 Aptabase self-hosted (Docker, same EC2, analytics.<host>.sslip.io, TLS)
        │
        ▼
 Aptabase dashboard  ← Aryaman + (later) a public "stats" page if we want one
```

Failure mode: telemetry must never affect the product — wrapper is
fire-and-forget, buffers offline, drops on error, no retries that could
delay UI.

## 6. Rollout plan

1. **Discuss this doc** — agree events, defaults, and toggle wording.
2. Provision Aptabase on the EC2 (needs your approval to touch the server).
3. `Telemetry` wrapper + settings toggle + first-run notice (one screen,
   plain words: what we collect, what we never collect, link to this doc).
4. Instrument the 9 events. Ship in the next release across all platforms.
5. Two weeks of data → first adoption review: feature ranking, session
   distribution, retention snapshot.
6. Revisit monetization question with that evidence.

## 7. Open questions for discussion

- Default on with notice vs. explicit opt-in? (Opt-in is cleaner ethically;
  opt-out gives usable data volumes at our current scale.)
- Do we want a public stats page (builds trust, costs nothing with Aptabase)?
- Country breakdown: keep or drop entirely?
- Should `error_surfaced` include the relay region for debugging, or is that
  creeping toward infrastructure logging that belongs in the relay itself?
