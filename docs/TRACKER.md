# Tether issue tracker

Status: 🔴 open · 🟡 in progress · 🟢 fixed (needs your check on device) · ✅ verified
Priority: P0 = breaks core use · P1 = important · P2 = polish/verify · P3 = housekeeping

Last updated: 2026-12-09 (Mac + web on 0.23.1). #5: ~250 ms/window, parallel; slowness was the CPU storm. #6: capture window after negotiation 2 s → 0.3 s. #7: all platforms green. #8: smoke test fixed.

## Open

| # | Pri | Status | Issue | What we know | Plan |
|---|-----|--------|-------|--------------|------|
| 1 | P0 | 🟢 | **Screen freezes on phone after a 3-finger Spaces swipe** (iOS PWA). Mac switches the Space, touch lands correctly, but the phone keeps showing the old frame. | Control channel is fine (touch works), so the video stopped updating. Either the Mac stops sending frames after the Space switch, or the phone's decoder is stuck after packet loss waiting for a keyframe. Diagnostics currently stop 60s into a session, so we can't tell which. | Re-arm host + phone video stats for 30s after every switch/swipe; phone detects "frames stopped decoding" and asks the Mac to restart the video track (forces a fresh keyframe), rate-limited. Reproduce with you while watching logs to confirm the cause. |
| 2 | P0 | 🟢 | **Switching Screen 1 ↔ Screen 2 sometimes breaks** (same frozen-frame symptom). | Display switch swaps the capture track (no renegotiation). Resolution changes 1710×1112 ↔ 1920×1080, which needs a clean keyframe on the phone. Likely the same root cause as #1. | Same as #1, plus log every switch with before/after frame counts. |
| 3 | P1 | 🟢 | **Board / sessions: seamless Claude Code across Mac + phone** (Google-Doc-like: start on laptop, continue on phone, type from either). | Decided: shared terminal (tmux) for new sessions + live view for existing ones. tmux 3.8 installed. You use **Warp**, which has no automation interface, so existing Warp sessions get a live progress view + "Continue on phone" (move into a shared session), not typing into the old Warp tab. | `claude` wrapper → every session runs in a shared tmux (normal-terminal look, resizes to the active device); board lists real sessions with Claude's own titles + live state; tap → same terminal on phone. |
| 3a | P1 | 🟢 | Board reads whole session files on the Mac's main thread (this session's file is 7.5 MB) | Freeze risk on every board refresh. | Read only the file tail, on a background isolate. |
| 3b | P1 | 🟢 | Board garbles folder names with dashes (`yelo-studio-poc` → `yelo/studio/poc`) | Decodes the folder name instead of reading the real `cwd`. | Use the `cwd` field stored in the transcript. |
| 3c | P1 | 🟢 | Board session names wrong (uses your first pasted message) | Transcripts carry Claude's `ai-title` (e.g. "Tether iOS PWA connection delay"). | Use latest `ai-title` / custom title. |
| 3d | P1 | 🟢 | Board shows no real state (working / running tool / waiting for you / ended) | Not derived today. | Derive from transcript tail + running `claude` processes. |
| 4 | P1 | 🟢 | **Dock: "Windows" toggle** at the top — on: the Dock shows every app's windows inline as live preview cards (4 per row, scrolling), grouped by app; off: today's app-icon view. Replaces long-press as the main way in. | Window list + previews + raise-exact-window already exist on the Mac (0.21.0). | Toggle in Dock top bar; inline grid of previews per app; tap a preview = bring that window to front; refresh previews on demand only (no idle cost). |
| 5 | P2 | 🟢 | Window previews slow to load | Was during the Mac CPU storms (since fixed). Each preview normally ~250 ms. | Re-measure after #1; if still slow, capture in parallel and stream smallest-first. |
| 6 | P2 | 🟢 | Short Mac CPU spike when a session starts (capture runs ~2 s to set up video, then pauses) | Now ~2 s instead of continuous; sessions no longer storm. | Measure on device; consider negotiating video without starting capture. |
| 7 | P2 | ✅ | Verify release 0.22.0 built on every platform (Windows, Android, macOS, Linux, web) | Linux fixed in CI; macOS fixed by lockfile. | `gh run list` / release assets check. |
| 8 | P3 | 🟢 | Old `test/widget_test.dart` app-startup test fails (pre-existing, before this work) | Not caused by recent changes. | Fix or replace with a real smoke test. |

## Fixed — please verify on your phone

| # | Version | Fix |
|---|---------|-----|
| 9 | 0.20.0 | "Bad element" error on connect + 10–20 s connect delay |
| 10 | 0.20.1 | iOS PWA keyboard didn't open from the screen view |
| 11 | 0.21.2 | Mac pinned at 100% CPU / 2 GB (screen-list thumbnails on the main thread, reconnect storm) |
| 12 | 0.21.3 | Terminal dead after reconnect; screen view black after reconnect; leaked listeners/timers per session |
| 13 | 0.21.4 | Duplicate background connections fighting each other (never disconnected) |
| 14 | 0.21.4 | Borderless full-screen view (Fill / Fit toggle) |
| 15 | 0.21.4 | 3/4-finger gestures act on the viewed display (external monitor); display choice kept across reconnects — **partly superseded by #1/#2** |
| 16 | 0.21.4 | Two devices no longer kick each other ("Opened on another device") |
| 17 | 0.21.5 | Session killed itself right after connecting (grey screen) |
| 18 | 0.21.6 | Screen view shows "Connecting to your screen" until real frames decode, with Retry |
| 19 | 0.22.0 | Relief: danger orb under memory pressure, Free memory (purge), Deep clean (script), memory hogs |
| 20 | 0.22.0 | Dock double-tap opens window switcher (to be replaced by #4's toggle) |
| 21 | — | `~/clean-caches.sh` made safer and gentler (backup: `~/clean-caches.sh.bak-20261209`) |
