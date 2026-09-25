# Tether Servers — Platform Tracker

Master tracker for the Servers module as it grows from YELO-internal to a
**commercial, multi-team product**. Nothing here may be YELO-specific or
hardcoded. Read this before building any feature.

## North-star principles (apply to EVERY feature)

1. **Generic & dynamic.** No hardcoded hosts, users, container names, paths, log
   formats, repos, or ports. Everything is discovered from the server at runtime
   or configured by the user. YELO is just one tenant.
2. **Configure once, persists locally.** Any setup a user does (log sources,
   repo paths, parser profile, code-server URL, alert rules, AI key, snippets,
   people…) is saved locally per-server (or globally where it makes sense) so
   they never redo it. Keyed by server id; survives restarts.
3. **Flexible with clear guidance.** Sensible auto-detected defaults, but every
   choice is overridable, with plain-English help so a new user knows exactly
   what a setting means (the InfoLabel pattern).
4. **Safe & auditable.** Mutations are confirm-gated, respect read-only mode,
   and are written to the ops audit log. Nothing destructive is one click.
5. **Light.** No agent on the server, egress-minimal, polling pauses when hidden,
   secrets in the OS keychain.

## Per-server config store (the persistence backbone)

A generic key/value config saved per server id (and a global scope), so every
feature's setup sticks. Examples of what gets stored, all optional/overridable:
- log sources (labels + how to read them), parser profile choice
- repo paths for the Git panel, deploy targets
- code-server URL, disk-explorer roots
- alert rules, AI provider/key ref, snippets, people directory

No value is required up front — features auto-detect, then remember what the
user picks or edits.

## Feature status

Built earlier: Servers desktop (dashboard/files/terminal/editor/PM2/deploy/
tunnels/code-server/palette), Fleet Monitor (3-tier), auto-update, installers.

This epic (developer + DevOps), all to the principles above:
- [x] Ops audit log + read-only ("safe") mode — cross-cutting.
- [~] Access Manager — people/pubkey directory + guided grant (scope→account→
      person) + revoke. Grant/ops logic done + audited; UI sections + review
      screen still to finish.
- [ ] Snippets / command library (run on host or fleet).
- [ ] Live log viewer (see design below).
- [ ] Container management (Docker).
- [ ] Disk usage explorer.
- [ ] Historical metrics (local trends).
- [ ] Alerts + notifications.
- [ ] Git panel.
- [ ] AI ops assist.

## Live Log viewer — design (from studying the YELO pm2-log-dashboard)

How the existing dashboard works (runbook + beta-setup on the Desktop):
- Zero-dep node reads `pm2 jlist` → resolves each app's `pm_out_log_path` /
  `pm_err_log_path` → `tail`. Parsing/grouping is client-side.
- Must **strip ANSI + the pm2 line prefix** before regex or nothing parses.
- Live = stream new "from now"; history on demand; live auto-pauses after idle.
- Groups Morgan access lines by API (status colors, latency); errors separate.
- Beta is containerized → `docker exec <container> pm2 …`; app runs cluster mode
  (N workers, same name, separate log files) and the dashboard **merges cluster
  workers in true time order** = the "club logs" requirement.

Tether's log viewer (generic + dynamic, no hardcoding):
- **Source discovery**: pick context (Host or any discovered Docker container via
  ExecTarget). Inside it, list PM2 apps from `pm2 jlist` (names + all cluster
  workers + out/err paths). ALSO allow arbitrary file sources (any path) and
  `journalctl -u <unit>` / `docker logs <id>` — so teams without PM2 work too.
- **Club**: select one or many apps/workers/files → gather every matching log
  file → tail + merge. Live merge via `tail -F f1 f2 …` (arrival order = time
  order); labels each line with its source. History via `tail -n`.
- **Parser profiles (configurable, persisted per server)**: default "generic"
  (raw + ANSI strip + level/timestamp heuristics). Optional "Morgan/PM2" profile
  matches `METHOD /path STATUS ms` access lines + `-->TS :---: ...` app lines
  seen on YELO. Users pick/edit the profile; auto-suggested from a sample.
- **Study tools**: request grouping by endpoint (status colors, latency), errors-
  only toggle, level filter, global search (highlight, not hide), pause/resume,
  raw⇄parsed toggle, copy line/request. AI explain hooks into the AI assist.
- **Egress-light**: server-side `grep`/`tail` so only relevant lines cross; live
  pauses when window hidden (AppActivity).
- Everything the user selects (sources, profile, lines, filters) persists per
  server in the config store — set up once.

## Genericness retrofit (debt to clear before commercial)

Existing YELO-specific bits to make generic/opt-in later:
- `servers_home` seeds a "docs box" + backfills a `yelo-llama` code-server URL
  on first run → gate behind a "YELO sample" / first-run demo that any tenant
  can skip; ship empty by default.
- Deploy app assumes `deploy*.sh` + PM2 conventions → keep as discovered options,
  not assumptions.
- Log parser "Morgan/PM2" profile is one option among many, never the default.

## Build checklist per feature (Definition of Done)

- [ ] No hardcoded tenant values; all discovered or configurable.
- [ ] Setup persists per server (config store) — user configures once.
- [ ] InfoLabel help on every non-obvious control.
- [ ] Mutations: confirm + read-only guard + audit.
- [ ] flutter analyze = 15 baseline; verified on a real box.

## Progress update

Done this epic: Ops audit + read-only mode; per-server ConfigStore (persistence
backbone); Access Manager (grant/revoke, people directory, guided flow);
**Live Log viewer** — context switch (host/any container), club multiple PM2
apps + cluster workers into one merged live stream (`tail -F`), ANSI-stripped,
Morgan access-line + generic parser, search + errors-only, History, selection
persists per server. Wired as a desktop app. analyze=15 throughout.

Remaining: Snippets, Container management, Disk explorer, Historical metrics,
Alerts, Git panel, AI ops assist. All to the North-star principles above.

## Progress update 2

All 10 epic features shipped (generic, persist-per-server, safe, analyze=15):
Audit+read-only, Access Manager (clarified "Login user" + searchable to scale
to 100s), Live Logs (club PM2 workers), Snippets, Containers, **Disk explorer**
(du tree, read-only), **Git panel** (branch/status/log/fetch/pull, per-server
path), **AI ops assist** (read-only diagnostics + configurable OpenAI/Ollama
endpoint, key in keychain), **Alerts** (threshold rules w/ hysteresis on the
fleet -> in-app bell + history + best-effort native notification), **Historical
metrics** (local persisted CPU/mem trend shown in the server view).

Also: ⌘K clears the terminal (palette moved to ⌘⇧P); Terminal/Logs/Snippets/Git
open multiple windows. Onboarding walkthrough auto-includes every desktop app +
new steps for shortcuts, multi-window, and the home-level tools (Fleet/Access/
Alerts/Audit).
