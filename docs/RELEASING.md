# Releasing Tether + zero-friction auto-update

How a new version reaches everyone with (almost) no user action.

## The pipeline (all on infra you already have)
1. **Build** — GitHub Actions (`.github/workflows/release.yml`) builds macOS,
   Windows, Linux, Android on a git tag `vX.Y.Z`. Free for public repos;
   ~2000 free min/month if private (a full build is ~20–40 min).
2. **Host** — artifacts upload to GitHub Releases (`ggaryaman12/tether-releases`).
3. **Distribute** — the Vercel site links to those, and `web/public/install.sh`
   gives a terminal one-liner. Vercel only hosts the site + the tiny script; it
   never builds the app.
4. **Update** — CI also publishes a signed **Sparkle appcast**; installed apps
   check it and update themselves.

## Install (hand this to DevOps)
```
curl -fsSL https://tether-topaz-ten.vercel.app/install.sh | bash
```
macOS → /Applications, Linux → ~/.local. Windows: download tether-windows.zip.
One time only — after that the app self-updates.

## Cutting a release
```
# bump version in app/pubspec.yaml  (e.g. 0.15.3+16 -> 0.16.0+17  — bump BOTH
# the semver AND the +build so Sparkle sees it as newer),
# and kTetherVersion in app/lib/core/update_check.dart to match.
git tag v0.16.0 && git push origin v0.16.0
```
CI builds every platform, uploads to Releases, and pushes an updated
`appcast.xml`. Done.

## How the zero-friction update feels to a user
- App is configured for **Sparkle** (macOS/WinSparkle on Windows): keys embedded
  in Info.plist, `SUEnableAutomaticChecks` + `SUAutomaticallyUpdate` = true.
- It checks the appcast in the background (daily, and on launch), silently
  downloads + verifies (EdDSA), and applies on next relaunch. The hub also shows
  an "Install" banner the moment a new version is seen. No download page, no
  drag-to-Applications, no reinstall.

## Setup checklist (do this once)

Your repo layout is already the correct one: **code stays private**
(`ggaryaman12/tether`), **releases are public** (`ggaryaman12/tether-releases`).
CI runs inside the private repo (GitHub gives ~2000 free Actions minutes/month;
a full build is ~20–40 min), builds every platform, and pushes only the finished
binaries to the public releases repo — so anyone can download without ever seeing
your code. Nothing to change about that.

Four things make the "download once, auto-update forever" loop work. Do them once.

### 1. `RELEASES_TOKEN` — lets CI publish the builds (easiest, do first)
A GitHub token so the build can push binaries + the update feed to the public
`tether-releases` repo.
1. Open https://github.com/settings/tokens/new (a "classic" token is simplest).
2. Note: `tether releases`. Expiration: your call (1 year is fine).
3. Tick the **`repo`** scope (covers contents:write on the releases repo).
4. Click Generate, copy the `ghp_…` value.
5. In the **private** `tether` repo: **Settings → Secrets and variables → Actions
   → New repository secret**. Name: `RELEASES_TOKEN`. Value: paste the token. Save.

### 2. `SPARKLE_ED_PRIVATE_KEY` — signs updates so they're trusted
Auto-update refuses any update not signed by *your* key — that's what stops someone
serving a fake "update". The app already ships the matching **public** key; CI needs
the **private** half to sign each release.
1. Get Sparkle's tools once: download the latest `Sparkle-*.tar.xz` from
   https://github.com/sparkle-project/Sparkle/releases and unpack it — tools are in
   `bin/`.
2. Check whether your Mac already holds the key (the public key `Z5OVf466…he0o=`
   in Info.plist came from somewhere):
   ```
   ./bin/generate_keys -p     # prints the public key currently in your Keychain
   ```
   - If it matches `SUPublicEDKey` in `app/macos/Runner/Info.plist`, export the
     private half (the Keychain will ask permission — click Allow):
     ```
     ./bin/generate_keys -x sparkle_private_key.txt
     ```
     Open `sparkle_private_key.txt` and copy the whole key line.
   - If there is **no** key or it doesn't match: run `./bin/generate_keys`, it
     prints a NEW public key. Paste that into `SUPublicEDKey` in Info.plist, commit,
     and cut one release the normal way. Updates flow from then on. (Clients only
     accept updates matching the public key baked into the build they already have.)
3. In the **private** repo: **Settings → Secrets and variables → Actions → New
   repository secret**. Name: `SPARKLE_ED_PRIVATE_KEY`. Value: paste the key. Save.

> Skip step 2 and releases still build + download fine — only the silent
> self-update is off (people upgrade by re-running install.sh).

### 3. The public releases repo needs a `main` branch
The signed update feed lives at `tether-releases/appcast.xml` on `main` (that's the
`SUFeedURL` baked into the app). Make sure `ggaryaman12/tether-releases` exists and
has a `main` branch — if it's empty, add a README once to create it.

### 4. Deploy the landing page (so the install one-liner works)
`curl … tether-topaz-ten.vercel.app/install.sh` only works once the landing page is
deployed with the script in place. Vite copies `web/public/install.sh` + `install.ps1`
into `dist/` at build time:
```
cd web
npm run build          # produces dist/ including install.sh + install.ps1
vercel deploy --prod   # or just `git push` if the Vercel project auto-deploys
```
Verify: `curl -fsSL https://tether-topaz-ten.vercel.app/install.sh | head -1`
should print `#!/usr/bin/env bash`, not a 404 page.

## CI notes (added 2026-10, as of v0.18.0)

- **Android "Build APK" sometimes fails with SIGTERM (exit 143)** — a flaky GitHub
  runner, not the code. After the run finishes, rerun just that job:
  `gh run rerun --job <android-job-id>` (or `gh run rerun <run-id> --failed`). It
  passes on retry with identical code.
- **Web (Vercel) deploy** previously hung ~7 min and failed the run. Fixed by pinning
  `npm i -g vercel@54.17.0`, setting `VERCEL_TELEMETRY_DISABLED=1`, and marking the
  deploy step `continue-on-error: true` so a web hiccup never blocks the native
  release. If it regresses, the native jobs still publish independently — deploy web
  manually from `app/build/web` (`vercel deploy --prod --yes` after writing
  `.vercel/project.json`).
- **A job showing `*` (running) during post-steps** (cache save, esp. Windows) has
  usually already uploaded its release assets — check the release, don't assume it's stuck.
- **Verify the whole release landed:**
  `gh release view vX.Y.Z --repo ggaryaman12/tether-releases --json assets --jq '[.assets[].name]'`
  → expect all six (linux.tar.gz, macos.dmg, macos.zip, windows-setup.exe, windows.zip, android.apk).

## Per-platform auto-update — what "new version → GET → upgrade" does

The in-app banner (hub + remote connect) appears whenever
`checkForUpdate()` sees a newer GitHub release. What its GET/INSTALL button does:

- **macOS / Windows** — Sparkle / WinSparkle (via `auto_updater`). Armed on every
  desktop launch by `LiveUpdate.initDesktop()` in `main()` (sets the appcast feed +
  a daily background check), reinforced by the Info.plist keys (`SUFeedURL`,
  `SUPublicEDKey`, `SUEnableAutomaticChecks`, `SUAutomaticallyUpdate`). GET →
  Sparkle verifies the EdDSA signature in `appcast.xml`, downloads, swaps the app
  bundle, and relaunches. Silent and one-click. (The CI `macos` job regenerates +
  signs `appcast.xml` each release — needs the `SPARKLE_ED_PRIVATE_KEY` secret.)
- **Android** — in-app. GET downloads the latest `.apk` from the releases repo
  inside the app (progress shown) and hands it to the system installer: one confirm.
- **Web** — the PWA self-heals: on launch `checkWebVersion()` compares the deployed
  version and hard-reloads a stale cache. Every release redeploys to Vercel, so web
  is always the latest build. No user action.
- **Linux** — no silent auto-update. The banner still shows the new version; users
  re-run `install.sh` (or download the tarball). (GTK/WebKit build deps make the CI
  linux job slow — 30-40 min is normal, not stuck.)
- **iPhone / iOS** — Apple forbids third-party apps from silently self-updating, so
  there is no "GET → auto-upgrade" like the desktop. iOS is **not in the CI release
  set** today. The two real paths:
  - **TestFlight** — needs a paid Apple Developer account ($99/yr); the TestFlight
    app then auto-updates builds. Best for a team.
  - **AltStore sideload** — free Apple ID; install the `.ipa` and AltStore re-signs
    it ~every 7 days. To support this, add a best-effort CI job on the macos runner
    (`flutter build ios --release --no-codesign`, zip `Runner.app` into
    `Payload/` → `tether-ios.ipa`, `continue-on-error`) and point iPhone users at it.
  The in-app banner sends iOS users to the releases page.

Android's gradle "Build APK" step occasionally dies with a runner SIGTERM (exit 143)
— flaky infra, not the code. Rerun just that job: `gh run rerun --job <android-id>`.
