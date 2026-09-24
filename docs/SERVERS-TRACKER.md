# Tether — Servers module: master tracker

> Living source of truth for the Servers feature (server management inside the
> Tether desktop app). Captures every workflow, requirement, server fact, and
> build-status item. Update as we go. If something here is wrong or missing,
> fix it here first.

Last updated: 2026-09-24 (session: docker-aware deploy redesign)

---

## 0. North-star principles (non-negotiable)

- [ ] **Faster than the terminal.** The headline metric. If a dev builds/deploys
      in ~2 min via SSH, doing it here must be *faster*, never slower. One-click,
      pre-filled, remembered choices, live output. No retyping, no hunting.
- [ ] **Interactive, not just a terminal.** Rich UI for the real tasks (pm2,
      git, frontend zip deploy), plus a full terminal as the escape hatch.
- [ ] **Dynamic + scalable.** Nothing hardcoded. Discover containers, projects,
      web dirs, services at runtime. Works on servers with different setups.
- [ ] **Safe.** No shell injection (validate ids/hashes/users, quote paths),
      confirm destructive actions, TOFU host keys, secrets only in OS keychain.
- [ ] **Tether must never break.** Everything additive; verify analyze baseline
      + release build after each milestone.
- [ ] **Top-tier, sellable UI.** 3D/server feel, wallpapers, walkthrough.

---

## 1. Servers & access (ground truth, verified this session)

### Beta box — `aryaman@54.203.41.228`
- Public, stable SSH (no VPN). `sudo -n` works (NOPASSWD) → no password prompts.
- **Docker host.** Containers discovered dynamically via `docker ps` (do NOT
  hardcode — these ids/names change):
  | id | name | image | notes |
  |----|------|-------|-------|
  | b16eddd4f9ce | yelo-beta-app-4 | yelo-beta-app:2.0 | |
  | 352c6fd2d59f | yelo-tata-headless-app-1 | tata-qmin:latest | healthy |
  | 91b2792a60de | exciting_keller | yelo-beta-app:2.0 | example container |
  | 3af149b5c5ca | kiosk-beta | b7705eb94038 | |
  | 1e7500640947 | yelo-billing | yelo-billing-server-img:1.0 | |
- Verified: `sudo -n docker exec <id> pm2 jlist` → valid JSON.
- Verified: `sudo -n docker exec <id> sh -c 'cd <dir> && git ...'` works.
- Web roots under `/apps/www/` (per-frontend dirs): `html`, `html-yelo`, plus
  domain dirs (`bga88.yelobeta.xyz`, `ga88.yelobeta.xyz`, …). Existing deploy
  scripts live in `/apps/www/html-yelo/` (`deploy-yelo-beta.sh`,
  `deploy-marketplace-test.sh`).

### Docs box — `aryaman.gupta@16.16.57.247`
- Behind VPN (drops frequently — retry w/ BatchMode + ConnectTimeout; strip
  banner noise: post-quantum / store now / upgraded / vulnerable / Permanently
  added). `sudo` NOPASSWD.
- **Holds the build/deploy pipeline** we built earlier:
  - systemd `yelo-deployer` — "Build a repo/branch on this box, deploy to beta."
  - WorkingDirectory `/opt/yelo-ai-server/deploy`, ExecStart
    `node /opt/yelo-ai-server/deploy/deployer.mjs`.
  - (STUDY end-to-end — see §4.)

---

## 2. Real developer workflows to make one-click (their exact steps)

### 2A. Backend deploy — git inside a container
```
ssh aryaman@54.203.41.228
sudo su
docker exec -it <container> sh            # e.g. 91b2792a60de
cd /apps/node-apps/yelo-server-dev        # varies per container
pm2 ls
git fetch                                 # branch e.g. beta_test
pm2 reload yelo-beta && pm2 logs yelo-beta
```
Also: cherry-pick a commit, `pm2 show`, `git pull`.

### 2B. Frontend deploy — zip onto host web root (varies)
```
ssh aryaman@54.203.41.228
sudo su
cd /apps/www/html-yelo                    # target web dir (per frontend)
# upload local build zip via SFTP:
put /Users/aryamangupta/Downloads/dist.zip /tmp
mv /tmp/dist.zip <target-pwd>             # confirm overwrite if prompted
rm -rf dist && rm -rf dist-serve          # DESTRUCTIVE — must confirm in UI
unzip dist.zip                            # choose "A" (overwrite all) if prompted
cp -r dist dist-serve
```
- Frontends deployed this way: **admin2, admin3, admin4, YELO Beta, XYZ, AMSBMS**
  (each = its own web dir under `/apps/www/`). Exact dir mapping: TODO confirm.

### 2C. Build scripts (docs box) → produce/deploy the above
- `yelo-deployer` / `deployer.mjs` builds a repo/branch on the docs box and
  deploys to beta. Study to see what it automates (frontends? backend? zip?).
- Beta-side helper scripts: `/apps/www/html-yelo/deploy-yelo-beta.sh`,
  `deploy-marketplace-test.sh`.

> NOTE: "still may vary" — treat every path/branch/container as user-editable
> and remembered per server, never hardcoded.

---

## 3. Pipeline study (end-to-end, from the real scripts)

### `deploy-yelo-beta.sh` (on-server build → rotate) — the canonical pattern
```
pushd .../yelo-dashboard-angular-beta-v2/
if [ no branch arg ]: git pull
else:                  git fetch --all; git checkout <branch>; git reset --hard origin/<branch>
npm run build-i18n-beta
if build ok:  rm -rf dist-serve-old; mv dist-serve dist-serve-old; mv dist dist-serve   # keeps 1 backup
```
### `deploy-marketplace-test.sh` — same shape, with an npm-install prompt
```
git pull / (fetch+checkout+reset --hard origin/<branch>)
prompt: npm install? → backup package-lock + node_modules, npm install (rollback on fail)
… build …
```
### Two frontend-deploy realities
- **A. Server-side build** (scripts above): git → npm build → rotate `dist`→`dist-serve`
  (with `dist-serve-old` backup). Scripts already exist & are battle-tested.
- **B. Local build + zip upload** (manual flow §2B): sftp `dist.zip` → mv → `rm -rf dist dist-serve` → unzip → `cp -r dist dist-serve`.

### Backend (container) — §2A, verified working via `docker exec`.

### `deployer.mjs` (docs box) — build-a-branch-here-deploy-to-beta
- [ ] **STUDY PENDING** (VPN down at study time). Path
      `/opt/yelo-ai-server/deploy/deployer.mjs`. Read when reachable; capture:
      what it builds (which frontends/backend), how it ships to beta, inputs.

---

## 4. Architecture / design decisions

### 4.1 ExecTarget (execution context) — the core abstraction
Every command runs somewhere. `ExecTarget` wraps a plain command for:
- **Host** — run as the SSH user (command as-is).
- **User** — `sudo -n -u <user> -i bash -lc '<cmd>'` (validated user).
- **Container** — `sudo -n docker exec <id> sh -c '<cmd>'` (validated id).
Containers discovered dynamically (`docker ps`). Paths single-quote-escaped,
ids/users/hashes validated → no injection. Processes/Deploy/Terminal all use it.

### 4.2 The SPEED play — run the server's OWN scripts, one click
- **Discover** existing `deploy*.sh` in web dirs + common locations → show as
  one-click "Deploy" buttons with an optional branch field. Runs the proven
  script with **live streaming output**. (Beats ssh+sudo+cd+script by far.)
- **Remember per server**: container, project path, web dir, last branch, last
  script/action — pre-filled next time. Zero retyping.
- **Live streaming** exec (not wait-then-dump) so npm builds show progress.
- **Saved actions**: user can pin any command/sequence as a one-click button.

### 4.3 Deploy app = three tabs
1. **Backend** — pick container + project → fetch/pull/cherry-pick → pm2 reload + logs.
2. **Frontend (build)** — pick/run a discovered deploy script + branch, stream output.
3. **Frontend (zip)** — pick local `dist.zip` + web dir → upload → guided
   `rm -rf dist dist-serve` (confirm) → unzip → `cp -r dist dist-serve`.

### 4.4 New SSH capability needed
- [ ] `execStream(cmd)` → live stdout/stderr stream (for build/deploy output).
- [ ] `listContainers()` → dynamic `docker ps` parse.

---

## 5. Build status

### Done (built, installed to /Applications, running)
- [x] SSH layer: connect (TOFU host key, auto-reconnect, metrics poll), `run`,
      `runResult`, `shell`, `sftp`, auth (keychain, ~/.ssh keys), metrics probe.
- [x] Desktop shell: windowing (drag/resize/z-order/min/max), 12 wallpapers,
      window chrome (traffic lights, open anim, **safety badge**), dock (hover
      magnify), top bar (live stats, switcher, clock).
- [x] Apps: Dashboard, Files (full SFTP), Terminal (**+dev snippet bar**),
      Editor, Applications (systemd), Domains, Databases, Settings.
- [x] Processes (PM2) app — host/user (⚠ needs container-awareness).
- [x] Deploy (git) app — host/user (⚠ needs container + frontend modes).
- [x] Picker ("Your Servers"), add/edit form (**+ "work as" user**), docs-box seed.
- [x] App safety metadata (read-only / changes-server / local) + descriptions.
- [x] Per-server `loginAs`.
- [x] Wired into host home via one additive "Servers" card. Tether baseline
      unchanged (analyze = 15 pre-existing issues, 0 new).

### Pending (this redesign)
- [ ] Finish `ssh/exec_target.dart` (currently header only).
- [ ] `execStream()` + `listContainers()` on ServerConnection.
- [ ] Processes → context selector (Host / user / container). Container pm2.
- [ ] Deploy → 3 tabs: Backend(container git+pm2), Frontend(run discovered
      script + branch, streamed), Frontend(zip upload → unzip → dist-serve).
- [ ] Deploy-script discovery (`deploy*.sh` in `/apps/www/*`, common dirs).
- [ ] Remember per-server choices + saved one-click actions.
- [ ] Interactive walkthrough overlay (`desktop/walkthrough.dart` = header only).
- [ ] Two-branding landing hub (Servers vs Screen/Remote) + more 3D.
- [ ] Study `deployer.mjs` on docs box (VPN was down).
- [ ] Verify analyze + release build + reinstall + relaunch.

---

## 6. Open questions to confirm with the user
- [ ] Exact frontend → web-dir mapping (admin2/3/4, XYZ, AMSBMS → which
      `/apps/www/*` dirs + which build script/branch each uses).
- [ ] Should "Deploy" prefer running the **existing on-server scripts** (fast,
      proven) vs. reimplementing the steps? (Leaning: run their scripts.)
- [ ] For zip deploy: keep a `dist-serve-old` backup (scripts do) before
      overwriting? (Leaning: yes — safer rollback.)
- [ ] Which servers should ship pre-seeded (docs box only, or + beta box)?

---

## 7. Progress log

### 2026-09-24 — docker-aware deploy landed
- [x] `ExecTarget` (host / user / container) + `shq` escaping + validation.
- [x] `ServerConnection.listContainers()` (dynamic `docker ps`) + `execStream()`
      (live streaming output).
- [x] Shared `ExecContextBar` (Host / work-as-user / each container).
- [x] Processes (PM2) now context-aware — reads pm2 inside the chosen container.
- [x] Deploy rebuilt into 3 tabs, all with a live streaming console:
      - Backend: container git (fetch/pull/cherry-pick) + pm2 reload/logs.
      - Frontend build: discovers `deploy*.sh` and runs them with a branch.
      - Frontend zip: SFTP-upload dist.zip → backup dist-serve → unzip → dist-serve.
- [x] Terminal: one-tap "enter container" (`sudo docker exec -it <id> sh`) +
      dev snippet bar (su / pm2 / git).
- [x] Full-project `flutter analyze` = 15 (baseline), 0 new. Tether intact.
- [ ] NEXT: walkthrough overlay, two-branding hub, study `deployer.mjs`, then
      remembered per-server choices + saved actions.

### 2026-09-24 (later) — experience layer + low-friction paths
- [x] Interactive walkthrough (coach marks): spotlights top bar, dock, and each
      app with what-it-does + safety badge; Next/Back/Skip/Esc; auto once per
      install; replay via ? in the top bar.
- [x] Two-branding landing hub (`lib/tether_hub.dart`): "Screen" (existing host
      home, untouched, pushed as a route) vs "Servers", animated motifs + hover
      tilt. Wired in `main.dart` for desktop only; web/mobile path unchanged.
- [x] Low-friction paths: `PathField` + `RecentPaths` — Backend project path
      auto-discovers git projects in the chosen context and remembers picks;
      Frontend zip remembers local zip (offers ~/Downloads/*.zip) + web dir;
      Frontend build remembers branches. Per-server memory.
- [x] Full analyze = 15 (baseline), 0 new.
- [ ] `deployer.mjs` study still pending (docs-box VPN down).

---

## 8. deployer.mjs — STUDIED (docs box, /opt/yelo-ai-server/deploy/deployer.mjs)
Node HTTP console on 127.0.0.1:4910 (nginx `/deploy/`, PM/systemd `yelo-deployer`,
basic-auth `DEPLOY_PASS`). Builds a repo/branch ON the docs box, then zips →
scp → unzips into the beta web dir. Streams every step; one job at a time (lock).

### Frontend targets (authoritative — the admin2/3/4/xyz/ams mapping)
Repo **dashboard** (`~/dev/yelo-dashboard-angular`, node 20, heap 5G,
build dev=`build-i18n-dev` / beta=`build-i18n-beta`):
- admin2 (beta) → /apps/www/html-yelo/yelo-dashboard-angular-beta/yelo-dashboard-angular-beta-v2
- admin3 (beta) → /apps/www/html-yelo/yelo-dashboard-angular-beta-v2
- admin4 (beta) → /apps/www/html-yelo/yelo-dashboard-angular-beta-v4/yelo-dashboard-angular-beta
- admin5 (beta) → /apps/www/html-yelo/yelo-dashboard-angular-beta-v5
- dev-4/7/8/9/12 (dev) → /apps/www/html-yelo/yelo-dashboard-angular-dev-*

Repo **marketplace** (`~/dev/yelo-marketplace-webapp`, node 16, heap 12G):
- yelobeta → /apps/www/html/yelo-webapp-beta
- ams (amsbdmnas.com) → /apps/www/html/yelo-marketplace-webapp-v2

### deployer.mjs flow (per job)
1. `git fetch --all --prune && git checkout <branch> && git pull --ff-only` in repo dir.
2. **Memory guard**: if free RAM < heapGB+2, `systemctl stop ollama` to free the
   model; abort if still short (never OOM the box); restart ollama after.
3. `nvm use <node>; rm -rf dist && npm run <build-i18n-{dev|beta}>`.
4. Phase "built" → awaits human confirm (auto-cancels after 20 min).
5. Deploy: `zip -rq dist.zip dist` → `scp dist.zip beta:/tmp/...` →
   `ssh beta sudo bash -c 'cd <path>; rm -rf dist dist-serve dist.zip;
   mv tmp dist.zip; unzip -o; cp -r dist dist-serve'`. Audited to audit.log.

### Implication for our app (future "Builds" surface — task)
- [ ] A **Builds** app that talks to this deployer's HTTP API (`/api/config`,
      `/api/branches?repo=`, `/api/build`, `/api/deploy`, `/api/state`) over an
      SSH **local tunnel** to 127.0.0.1:4910 — pick repo→target→branch, stream
      the live log, confirm deploy. Reuses our tunnel + streaming console.
- This is the cleanest "one-click builds" path: the proven server pipeline,
  driven from our UI. Also seeds the frontend target dropdowns from `/api/config`.

---

## 9. Status @ 2026-09-24 (session end-of-day)

### Shipped + in the running build
Desktop shell (windowing, 12 wallpapers, dock, top bar, safety badges, 3D
window-unfold + dock lift); apps: Dashboard, Files (SFTP), Terminal (snippet
bar + one-tap "enter container"), Editor, Applications (systemd), Domains,
Databases, Settings, **Processes (PM2, context-aware)**, **Deploy (3 tabs:
backend git+pm2 / frontend run-script / frontend zip, live-streamed)**,
**Tunnels (port forwarding)**; picker with **host groups** + **SSH-config
import**; **command palette (⌘K)**; **paste files → /tmp (⌘⇧V / top-bar / ⌘K)**;
auto-open Terminal on connect; interactive walkthrough; idle-efficiency
(animations + metrics pause when window unfocused/hidden). Two-branding hub in
main.dart. dartssh2 + super_clipboard deps (both verified additive). Tether
untouched — analyze = 15 baseline, 0 new, every milestone.

### Fixed this session
- [x] **SFTP upload bug**: `SftpFileWriter implements Future`, so
      `await file.write(...).done` called `.done` on null → "NoSuchMethodError:
      getter 'done' on null". Fixed to `await file.write(stream)` (no `.done`)
      in clipboard_upload, frontend_zip_tab, and sftp_browser (uploadFrom).
- [x] Command palette yellow-underline text (wrapped in Material).

### In flight (this batch)
- [ ] Embedded code-server "Code" app (flutter_inappwebview, per-server URL,
      on-demand/zero-idle) — behind dependency-safety gate.
- [ ] DevOps getting-started one-pager (docs/).
- [ ] GitHub Actions cross-platform installers (dmg/msi/deb/AppImage).

### Backlog / ideas
- [ ] Builds app driving deployer.mjs over an SSH tunnel (see §8).
- [ ] Editable snippets; host groups drag-reorder; optional encrypted team
      host-list sync (secrets stay local).
