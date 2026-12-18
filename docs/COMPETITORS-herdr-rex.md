# Competitor study — Herdr & Rex (Dec 2026)

Studied 2026-12-18 from herdr.dev, herdr.dev/blog, superlogical.com/rex, superlogical.com/updates and GitHub.

## Summary

Both are **terminal-first** tools for the multi-machine, AI-agent workflow.
Hostpocket's gap: we control the **whole computer** (screen, touch, apps, system,
monitor, relief) *and* the terminal/agents. Lead with that.

## Herdr — herdr.dev

- **What:** native desktop app (macOS / Windows / Linux) for running coding agents;
  agents live in `herdr-core` (background server) and keep running when the app is closed.
  iPhone / iPad / Android apps to check status and open live terminals. Multi-machine
  sidebar over SSH. Agent→agent handoff. Customised *by prompting your agent*
  (plain-text config in `~/.config/herdr-app` + an AGENTS.md).
- **Open protocol:** OSC 7501 — any agent/script reports working / done / needs-you in one line.
- **Price:** free, Apache-2.0 (app, core, TUI).
- **Traction:** `herdrdev/herdr` (TUI) **55.8K★** created 2026-03-27; `herdr-app` 4.2K★;
  `herdr-core` 1.3K★. Joined **Y Combinator** (Aug 2026), **$6M seed** (Sep 2026).
  Homepage stats bar: 877 layouts · 1771 mods · 1511 people.
- **Present on:** GitHub (primary growth engine), X @herdrdev, Discord, App Store, Google Play, blog.
  Not visible: Product Hunt, Hacker News, YouTube, Reddit, newsletter.
- **Marketing:**
  - Hero "No two Herdrs look alike." / "One sentence in. A different app out." /
    footer "Made for your agents. Remade by them."
  - **Community gallery** of user layouts + mods (credited creators) = social proof + UGC.
  - Stats bar, one-line install commands (sh + ps1), FAQ, final CTA repeat.
  - Blog mix: release notes, engineering deep dives ("Ten agents, three clients, 95% less CPU"),
    opinion essays ("Coding agents are becoming runtimes"), funding news.

## Rex — superlogical.com/rex

- **What:** "The magical, modern terminal." Sessions run on a Rex Server (local or remote) so they
  persist across disconnects and devices. Multiplexer + low-latency protocol (Tailscale/SSH),
  shared clipboard, drag-drop upload into remote shells, port forwarding, program status
  (working / waiting / done), auto-restart, `rex run|wait|capture|send|events` CLI + Lua.
  Built on libghostty. macOS, iPhone/iPad, Windows (alpha); server on Linux/FreeBSD.
- **Price:** free, no account, self-hostable, "no telemetry".
- **Team credibility:** ex-Ghostty, HashiCorp, Heroku, Vercel.
- **Traction:** private beta (~50) → public testing → **~140,000 invites** → GA 2026-12-03.
- **Present on:** website, X @superlogical, App Store, changelog, press kit, enterprise sign-up.
  Not visible: GitHub, Discord, Product Hunt.
- **Marketing:**
  - One crisp sentence: "Make any machine in the world feel like localhost."
  - Staged scarcity launch (waitlist → beta → invites → GA), each stage an announcement.
  - Trust block (free, no account, self-host, no tracking). "Rex at work" enterprise section.
  - Big product screenshots, short animated demos, glass capsule icons, repeated Download/Docs CTA.

## What Hostpocket takes (priority order)

1. **GitHub is the launch channel** (Herdr 55.8K★ came from the repo). Polish README
   (hero GIF, 3-line pitch, install commands), topics, then a **Show HN** (neither has one).
2. **Support OSC 7501** in the Agent Board → anything that reports to Herdr shows up in
   Hostpocket; launch line "works with the Herdr status protocol".
3. **Discord** community (we have none).
4. **Positioning copy:** "Not just a terminal. Your whole computer." / Rex-style one-liner:
   "Close the lid. Keep working from your phone." Comparison FAQ
   (vs TeamViewer / Chrome Remote Desktop / Herdr / Rex).
5. **Localhost angle** for devs (live preview / port forwarding over P2P).
6. **Setups gallery** (UGC) → repost on Instagram.
7. **Staged launch waves** (founding users → public beta → GA) for repeat announcements.
8. **Engineering blog posts** aimed at HN.
9. **Live stats bar** on landing fed by the `web-logs` download tracker (once numbers are worth showing).
10. **Press kit + public changelog.**

**Careful:** Rex claims "no telemetry". Hostpocket has anonymous opt-out stats — never claim
"no tracking"; say "anonymous, opt-out, never any content".

**Gap:** both ship real App Store apps (Herdr also Google Play). We are PWA + APK; store
presence needs Apple dev account ($99/yr) — after billing is sorted.
