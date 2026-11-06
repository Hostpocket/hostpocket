# AGENTS.md — start here

You are working on **Tether**, a cross-platform **Flutter + Rust** app (macOS,
Windows, Linux, Android, web). Before doing anything, **read [`docs/HANDOFF.md`](docs/HANDOFF.md)
end to end** — it is the current master context: what Tether is, where we stand
(v0.18.0, shipped on every platform), architecture, the build/release/debug
playbooks, known issues, and the open work. Then skim the deeper docs it links.

## Fast facts
- Work on `main` (`github.com/ggaryaman12/tether`). Releases go out via a git tag
  `vX.Y.Z` → CI builds all platforms + web and publishes assets to
  `github.com/ggaryaman12/tether-releases`.
- After any Dart change, `flutter analyze` must stay at **15 issues (zero new)**.
  SDK on this machine: `/Users/aryamangupta/YELO/flutter/bin/flutter`.
- A version bump touches **two files**: `app/pubspec.yaml` and
  `app/lib/core/update_check.dart` (`kTetherVersion`) — keep them equal.
- Build + install macOS locally: `bash scripts/build-macos.sh`
  (then relaunch `/Applications/tether.app`).

## What's active right now
- **Termius → Tether migration**: CLI (`tools/termius-migrate/`) + in-app
  **Servers → Migrate** screen. Shipped in v0.18.0, verified on macOS.
- **Open blocker:** Linux "Termius not found" — detection needs snap/flatpak/AppImage
  paths. See HANDOFF §9 and §11.

## Gotchas that will bite you
- `git commit -m` with a `!` is mangled by zsh history expansion → use `git commit -F <file>`.
- zsh does NOT word-split unquoted variables → use arrays in loops.
- macOS GUI apps don't inherit your shell PATH → shell out via `/bin/zsh -lc`.
- The Servers module is multi-tenant/**generic** — never hardcode a host, user, or tenant.

Everything else: **`docs/HANDOFF.md`**.
