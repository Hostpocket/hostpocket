# Tether — Field Issues Tracker

Issues reported from real installs (teammate's MacBook + owner's Mac), with root
cause and fix. Newest batch: **v0.17.5**.

Legend: ✅ fixed · 🔁 systemic guard added · ⏳ needs one-time setup

---

## #1 — Hardcoded "docs box" server shipped to every install ✅

- **Reported:** A `docs box` server (`16.16.57.247`) appeared pre-added on a
  fresh install on someone else's Mac.
- **Root cause:** `servers_home.dart` seeded a hardcoded profile on first run
  (`aryaman.gupta@16.16.57.247`, code-server `yelo-llama.yelo.solutions`). It
  leaked the owner's internal box to everyone and violated the
  "generic / no hardcoding" rule.
- **Fix (v0.17.5):**
  - Removed the first-run seed entirely — new installs start empty (Add tile +
    Import button).
  - Added a one-time cleanup (`_removeSeededDemoServer`, flag
    `tether.servers.unseed.v1`) that deletes the seeded box from installs that
    already have it, matched by its exact signature (host + code-server URL) so
    a user-created server is never touched.

## #2 — Remote control (Screen) stuck on "connecting" ✅ 🔁

- **Reported:** Friend opened the web app on iPhone Safari, scanned the Mac's
  QR, entered the password, hit Connect → stuck on "connecting"; the host
  received no request.
- **Root cause:** The **web remote client was stale**. It is the Flutter app
  built for web (Vercel project `web` → `web-gold-three-59.vercel.app`) and had
  not been rebuilt/redeployed in ~7 weeks — it reported **0.15.3** while the
  host was **0.17.x**. The web client was never part of the release pipeline, so
  it silently drifted from the host's pairing/signaling protocol. Signaling
  server (`wss://52-66-24-29.sslip.io/tether/ws`) was healthy; both clients used
  the same URL — the mismatch was the client build.
- **Fix (v0.17.5):**
  - Rebuilt the web client from current source and deployed it — the stable URL
    now serves **0.17.5**, matched to the host.
  - 🔁 **Systemic:** added a `web` job to `.github/workflows/release.yml` that
    rebuilds and redeploys the web client on **every** tagged release, so it can
    never drift again. The job always builds web (a broken web build now fails
    the release) and deploys when `VERCEL_TOKEN` is set.
  - Added `scripts/deploy-web.sh` for manual/out-of-band deploys.
- ⏳ **One-time setup:** add a durable Vercel token so CI can deploy
  automatically (see "Release process" below). Until then, deploy with
  `scripts/deploy-web.sh`.

## #3 — "Import" found nothing despite many servers ✅

- **Reported:** Owner/friend connect to lots of servers, but Import brought in
  nothing.
- **Root cause:** Import only parsed `~/.ssh/config`. People who connect with
  `ssh user@host` never create a config file — their hosts live in
  `~/.ssh/known_hosts` (confirmed on the owner's Mac: no `config`, 33 plain
  `known_hosts` entries). Import ignored `known_hosts` entirely.
- **Fix (v0.17.5):** `ServerStore` now also reads `~/.ssh/known_hosts`
  (`discoverFromKnownHosts`), merged with `config` and deduped by `host:port`
  (`discoverImportableHosts`). Handles `[host]:port` and comma lists; skips
  hashed (`|1|…`) entries (unrecoverable) and `@` markers; defaults the login
  user to the local account name (what a bare `ssh <host>` uses). The import
  dialog notes you can set the login user after importing.

## #4 — Clarify: what is `web-gold-three-59.vercel.app`? ✅

- **Answer:** Correct — it is **not** the landing page. It is the Tether app
  built for **web** (the browser remote-control client / PWA). The landing page
  (download + `install.sh`) is a separate React site at
  `tether-topaz-ten.vercel.app` (Vercel project `tether`).

---

## Release process — every client ships together

A tagged release (`vX.Y.Z`) now builds and publishes **all** clients from one
source revision, so versions can't drift:

| Client | Built by | Published to |
| --- | --- | --- |
| macOS / Windows / Linux / Android | `release.yml` jobs | `ggaryaman12/tether-releases` (GitHub Release) |
| Web (PWA remote) | `release.yml` `web` job | Vercel project `web` → `web-gold-three-59.vercel.app` |

Desktop auto-updates (Sparkle/WinSparkle); the web PWA self-heals stale caches
(`version_gate` + `hard_refresh`) once a newer build is deployed.

### One-time: enable CI web deploys
CI needs a Vercel token to deploy the web client:
1. Create a token at <https://vercel.com/account/tokens>.
2. `gh secret set VERCEL_TOKEN --repo ggaryaman12/tether` (paste the token).

Project linkage is already wired in the workflow (non-secret):
`VERCEL_ORG_ID=team_cP7mpiyqbHsgKZnVQ7QhTON2`,
`VERCEL_PROJECT_ID=prj_aDdM3fDzrP0ZufLE0jOdiNgIbbLn`.
