# HANDOFF — Tether (read this first)

> Last refreshed: **2026-10-09, at v0.18.0.** This supersedes the original
> Jul-2026 handoff. If this conflicts with older docs, this wins. Older docs
> (`SPEC.md`, `ARCHITECTURE-DECISION.md`) are still valid for original design intent.

You are an AI agent taking over an **in-progress, already-shipping** product. Read
this whole doc, then skim the "deeper docs" at the end. Everything pushes to `main`
on github.com/ggaryaman12/tether; releases go out via git tags.

---

## 1. What Tether is

A cross-platform **Flutter + Rust** app with two product surfaces on one codebase,
one signaling server, and one P2P transport:

1. **Phone remote for always-on AI coding agents** (original vision) — an agent
   (Claude Code, Codex…) runs 24/7 on your computer; from your phone you watch its
   terminal, approve/steer it, and drop into full remote desktop. P2P WebRTC
   (DTLS-SRTP), a **blind** signaling relay (SDP/ICE only), free & self-hostable.
   See `docs/SPEC.md`.

2. **Servers cockpit (DevOps / SSH) + Termius migration** (the active work) — a
   Termius-style SSH client: connect, live terminal, file browser, service/fleet
   monitoring, ops audit + read-only safety, an SSH **key vault**, bulk host
   import, and one-click **Migrate-from-Termius**. Goal: win DevOps teams off
   Termius. Master tracker + rules: `docs/SERVERS-PLATFORM.md` (everything must be
   generic — no hardcoded hosts/users/tenants).

Platforms shipping today: **macOS, Windows, Linux (desktop), Android (.apk), and a
Flutter web remote client.** iOS exists in the tree but is not in the release set.

Owner constraints (sacred): remote-desktop must be *smooth* (real hardware-encoded
video, never screenshots-over-datachannel); free & self-hostable (no paid SDKs);
push everything to `main`.

---

## 2. Current state — v0.18.0 (released, live everywhere)

- Latest tag `v0.18.0`; all six assets published to `ggaryaman12/tether-releases`
  and the web client deployed to Vercel (`web-gold-three-59`).
- The dev Mac usually has `/Applications/tether.app` at the current version
  (rebuild + relaunch after changes — §6).
- **`flutter analyze` baseline = 15 pre-existing issues. Keep it at 15 — a change
  must add ZERO new issues.** (All 15 live in core/host/remote; none in servers/.)

---

## 3. What shipped recently (the arc you're inheriting)

Newest first (`git log`):
- **Termius → Tether migration** — local, auditable extractor
  (`tools/termius-migrate/`) that decrypts the local Termius store *with Termius's
  own modules* (no reimplemented crypto) → OpenSSH `config` + key files; plus an
  **in-app "Migrate from Termius"** screen (Servers → Migrate). Deep dive in §9.
- **SSH key vault** (`app/lib/servers/keys/`, `models/key_store.dart`) — private
  keys live only in the OS keychain (flutter_secure_storage); metadata in prefs.
  Import by scanning `~/.ssh`, `~/Downloads`, `~/.aws`, or paste a PEM.
- **Bulk server import** (`models/server_store.dart`:
  `discoverFromSshConfig`/`discoverFromKnownHosts`/`importProfiles`;
  `servers_home.dart` `_importSshConfig`).
- **Servers cockpit** — fleet monitoring, ops audit, read-only safety, access, alerts.
- **CI/release hardening** — all native jobs green; the Vercel web-deploy hang was
  fixed (pin + non-blocking).
- **Signaling TLS** — cert on the signaling box renewed + auto-renew cron (§8).

---

## 4. Repository map

```
app/            Flutter app (the product). lib/ structure in §5.
core/           Rust FFI shim (enigo input injection) via flutter_rust_bridge v2.
signaling/      Rust axum blind WebSocket relay (SDP/ICE only).
loopback-test/  webrtc-rs end-to-end pipe test (CI gate).
web/            React + Vite landing page (tether-topaz-ten.vercel.app) + install.sh.
tools/termius-migrate/   Termius->Tether extractor (Node, zero deps). See §9.
scripts/        build-macos.sh, release-macos.sh, deploy-web.sh, publish_release.py, install.sh.
.github/workflows/release.yml   Release pipeline: tag vX.Y.Z -> all platforms + web.
docs/           This handoff + SPEC, architecture, servers trackers, releasing, field issues.
```

## 5. App module map (`app/lib/`)

- `main.dart` — entrypoint. `isDesktop` (mac/win/linux) shows the hub; host mode is
  mac/win only; on Linux the hub shows Servers + Remote doors (`hostMode:false`).
- `tether_hub.dart` — the hub/home.
- `servers/` — **the active area**:
  - `servers_home.dart` — "Your Servers" picker; header buttons (Monitor, Access,
    Keys, **Migrate**, Import, Audit); `_importSshConfig`, `_openMigrate`.
  - `models/server_profile.dart` — `ServerProfile` + `ServerAuthMode`
    {defaultKeys, keyFile, vaultKey, password}.
  - `models/server_store.dart` — persistence + bulk import (ssh config + known_hosts).
  - `models/key_store.dart` — `KeyStore.instance`, the SSH key vault.
  - `keys/key_vault_screen.dart` — vault UI (Import scan / Add paste / rename / delete).
  - `migrate/termius_migrate_screen.dart` — in-app Migrate-from-Termius (§9).
  - `ssh/ssh_auth.dart` (+ `vaultKey` path), `ssh/ssh_connection.dart`.
  - `server_form.dart`, `server_session.dart`, `fleet/`, `ops/`, `access/`, `alerts/`.
- `remote/` — remote client (connect_page, agent board, viewer).
- `host/` — host mode (screen publish, control center, host_home).
- `core/` — **`update_check.dart` (holds `kTetherVersion`!)**, protocol, device identity, prefs keys.
- `ui/tether_style.dart` — the `T.*` design tokens (colors, text styles, radius).
- `onboarding/`, `session/`, `signaling/`, `bridge/` (FRB), `dev/` (loopback smoke test).

## 6. Build / run / test / debug

**Flutter SDK on the dev machine:** `/Users/aryamangupta/YELO/flutter/bin/flutter`
(a separate checkout, not on PATH). Adjust to wherever Flutter lives for you.

- **Analyze (after every change):**
  `/Users/aryamangupta/YELO/flutter/bin/flutter analyze` → must say **15 issues**. Zero new.
- **Build + install macOS locally:** `bash scripts/build-macos.sh` → wait for
  `Installed: /Applications/tether.app` (~2–3 min; builds Rust core + Flutter,
  signs, installs).
  - Relaunch: `pkill -f "/Applications/tether.app/Contents/MacOS/tether"; open /Applications/tether.app`
  - Version check: `defaults read /Applications/tether.app/Contents/Info.plist CFBundleShortVersionString`
- **Rust / signaling:** `cargo test` (3 gates incl. WebRTC loopback);
  `cargo run -p tether-signaling` (:8787).
- **Web build:** `cd app && flutter build web --release --dart-define=TETHER_SIGNALING=wss://52-66-24-29.sslip.io/tether/ws`
- **Inspect the installed app's saved state (macOS debugging)** — prefs at
  `~/Library/Preferences/dev.tether.tether.plist` (app is NOT sandboxed). Flutter
  prefixes keys with `flutter.`:
  - servers: `defaults read dev.tether.tether flutter.tether.servers.v1`
  - key vault metadata: `flutter.tether.sshkeys.v1` (secrets are in Keychain, not here)
  - known hosts: `flutter.tether.knownhost.<ip>:<port>`

## 7. Release / deploy (how a version reaches everyone)

Full detail: `docs/RELEASING.md`. Short version:
1. Bump the version in **both** `app/pubspec.yaml` (`version:`) **and**
   `app/lib/core/update_check.dart` (`kTetherVersion`). Keep them equal (Sparkle
   compares them).
2. `git commit …` then `git tag vX.Y.Z && git push origin main && git push origin vX.Y.Z`.
3. CI (`.github/workflows/release.yml`) builds windows/macos/linux/android/web in
   parallel, uploads assets to `ggaryaman12/tether-releases` (via `RELEASES_TOKEN`),
   and deploys web to Vercel.
4. Installed apps self-update via **Sparkle** (macOS) / WinSparkle (Windows).
   **Linux has NO auto-update** — users re-run `install.sh`.
- **Verify a release:**
  `gh release view vX.Y.Z --repo ggaryaman12/tether-releases --json assets --jq '[.assets[].name]'`
  → expect all six assets (linux.tar.gz, macos.dmg, macos.zip, windows-setup.exe,
  windows.zip, android.apk).
- **Install one-liner (hand to users):**
  `curl -fsSL https://tether-topaz-ten.vercel.app/install.sh | bash`
- Web remote client: `web-gold-three-59.vercel.app`. Landing page: `tether-topaz-ten.vercel.app`.

## 8. Infrastructure

- **Repos:** code `github.com/ggaryaman12/tether` (work on `main`); public releases
  `github.com/ggaryaman12/tether-releases` (assets + Sparkle `appcast.xml` on main).
- **Signaling server:** `wss://52-66-24-29.sslip.io/tether/ws` on box `52.66.24.29`
  (AWS ap-south-1; ssh user `aryaman.gupta`, NOPASSWD sudo; Apache/httpd; Amazon
  Linux). TLS via certbot (sslip.io host, webroot `/var/www/tether-acme`), auto-renew
  cron `/etc/cron.d/certbot` + deploy hook reloads httpd. **If web shows
  "WebSocketChannelException Failed to connect", suspect an expired cert** — renew:
  `sudo certbot renew --cert-name 52-66-24-29.sslip.io --force-renewal`.
- **Vercel:** project "web" (`web-gold-three-59`). orgId
  `team_cP7mpiyqbHsgKZnVQ7QhTON2`, projectId `prj_aDdM3fDzrP0ZufLE0jOdiNgIbbLn`.
  `VERCEL_TOKEN` is a repo secret. Manual deploy from `app/build/web`: write
  `.vercel/project.json` then `vercel deploy --prod --yes`.

## 9. Termius → Tether migration (new, active — read carefully)

Termius removed its own export and encrypts everything locally, so we extract it
ourselves using Termius's own code.

- **How Termius stores data (macOS):** Electron app at `/Applications/Termius.app`;
  data in `~/Library/Application Support/Termius/IndexedDB` (encrypted). The
  encryption key (`localKey`, base64) is in the macOS Keychain (service `Termius`,
  account `localKey`). Native crypto modules at
  `…/Termius.app/Contents/Resources/app.asar.unpacked/node_modules/@termius/{keytar,libtermius}`.
  Relational model: `host → ssh_config → ssh_identity (username) → keys (private key)`.
- **The extractor** (`tools/termius-migrate/`, Node 22+, no npm deps):
  - `extract.mjs` — launches Termius with `--remote-debugging-port`, dumps every
    IndexedDB store via Chrome DevTools Protocol (values still encrypted), then
    spawns `ELECTRON_RUN_AS_NODE=1 Termius decrypt-child.cjs` to decrypt with
    Termius's OWN keytar+libtermius. Has `resolveTermius()` with per-OS path
    detection + `TERMIUS_EXECUTABLE`/`TERMIUS_RESOURCES` env overrides.
  - `decrypt-child.cjs` — finds `localKey` (keychain or dump), recursively decrypts.
  - `format.mjs` — resolves the relational model → writes `config`, `keys/`,
    `hosts.json`/`hosts.csv` into `~/termius-export`.
  - `README.md` — team-facing steps + fallback (`npx termius-local-export`).
- **In-app button:** Servers → **Migrate** (`migrate/termius_migrate_screen.dart`).
  Bundles the same scripts as Flutter assets (`app/assets/termius_migrate/`), drops
  them to disk, and on **macOS** runs the whole pipeline in one tap (via `/bin/zsh -lc`
  so the GUI app finds Node on PATH + seeds Homebrew paths), stages `~/.ssh/config`
  + keys, then opens the existing import. **Linux/Windows** show a copyable command
  + the same import handoff.
- **Verified:** macOS Termius 10.1.3 — extracted a host + key byte-identically
  (fingerprint matched the original `.pem`).

## 10. Known issues / flaky things

- **Android CI** occasionally fails at the gradle "Build APK" step with a SIGTERM
  (exit 143) — a **flaky GitHub runner, not the code**. Fix: once the run completes,
  `gh run rerun --job <android-job-id>` (or `gh run rerun <run-id> --failed`). Passes
  on retry with identical code. (Happened on the v0.18.0 release; rerun fixed it.)
- **Web CI deploy** used to hang ~7 min and fail. Fixed by pinning `vercel@54.17.0`,
  `VERCEL_TELEMETRY_DISABLED=1`, and `continue-on-error: true` (web never blocks the
  native release). If it regresses, deploy web manually (§7) — native jobs are
  independent and still publish their assets.
- **Signaling cert expiry** breaks web connect (§8).
- A GitHub Actions job shows `*` (running) during its slow post-steps (cache save,
  esp. Windows) even after it has already uploaded its release assets — don't mistake
  that for being stuck.

## 11. OPEN / next steps

1. **Termius migration on Linux — current live blocker.** A teammate on Linux hit
   "Termius not found". Linux Termius is usually **Snap / Flatpak / AppImage**, not
   `/opt/Termius`, so detection misses it. To do:
   - Extend `resolveTermius()` in `tools/termius-migrate/extract.mjs` **and**
     `_termiusInstalled`/paths in `migrate/termius_migrate_screen.dart` to cover:
     snap (`/snap/termius*`, data `~/snap/termius-app/current/.config/Termius`),
     flatpak (`~/.var/app/<id>/config/Termius`), AppImage (data `~/.config/Termius`).
   - Snap/Flatpak confinement may block the Keychain/libsecret read or the debug
     port — test and document. Fallbacks: `npx termius-local-export`, or Tether's
     known_hosts import + manual key copy.
   - Diagnostic to find a user's install: `ps -eo args | grep -i '[t]ermius'`,
     `snap list | grep -i termius`, `flatpak list | grep -i termius`,
     `find / -type d -iname app.asar.unpacked -path '*ermius*' 2>/dev/null`,
     `find ~ -type d -ipath '*ermius*/IndexedDB' 2>/dev/null`.
2. Original phone-remote phases still have gaps (multi-monitor picker, wiring the
   generated FRB input bindings, short-code pairing, reconnect resilience) — cross-
   check `docs/SPEC.md` and the servers trackers.
3. Keep the Servers module **generic** (`docs/SERVERS-PLATFORM.md` principles).

## 12. Conventions & gotchas (save yourself pain)

- **Push to `main`.** Commit early and often; the owner watches GitHub.
- **Version bump = two files** (`app/pubspec.yaml` + `app/lib/core/update_check.dart`),
  kept equal, or Sparkle won't see the update.
- **`flutter analyze` must stay at 15** (0 new). Run before every commit.
- **`git commit -m` with `!`** gets mangled by zsh history expansion — use
  `git commit -F <file>` or a `-m` message without `!`.
- **zsh does NOT word-split unquoted variables** (unlike bash) — use arrays in loops:
  `hosts=(a b c); for h in $hosts; do …`.
- **macOS GUI apps don't inherit your shell PATH** — when a desktop app shells out to
  `node`/tools, spawn via a login shell (`/bin/zsh -lc`) and/or seed PATH.
- **Servers module is multi-tenant/generic** — never hardcode a host, user, path, or
  tenant. YELO is just one tenant.
- Write large files in **chunks** (some editors/agents drop very large single writes).

---

## Deeper docs (read as needed)
- `docs/SPEC.md` — original full product/build spec.
- `docs/ARCHITECTURE-DECISION.md` — Flutter-first + Rust shim decision.
- `docs/SERVERS-PLATFORM.md` — **read before building any Servers feature** (north-star
  principles + architecture).
- `docs/SERVERS-TRACKER.md`, `docs/SERVERS-FIELD-ISSUES.md` — servers progress + field bugs.
- `docs/RELEASING.md` — full release + Sparkle + one-time secrets setup.
- `docs/FLEET-MONITOR.md`, `docs/DEVOPS-GUIDE.md` — monitoring / ops.
- `tools/termius-migrate/README.md` — migration tool usage + fallback.
- `docs/PROGRESS.md` — historical running log (stale after Jul 2026; **this handoff is
  the current source of truth**).
